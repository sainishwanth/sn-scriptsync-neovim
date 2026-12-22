local M = {}

local function file() return vim.api.nvim_buf_get_name(0) end

local subcommands = {
  push = function() require("nowsync.sync").save() end,
  -- kept from earlier versions; it no longer skips the production prompt
  ["push!"] = function() require("nowsync.sync").save() end,
  pull = function(args)
    if not args[1] then
      vim.notify("Usage: :NowSync pull <table> [encoded query]", vim.log.levels.WARN)
      return
    end
    local query, id = table.concat(vim.list_slice(args, 2), " "), nil
    if query:match("^sys_id=%w+$") then query, id = nil, query:match("=(%w+)$") end
    require("nowsync.sync").pull(args[1], query, { sys_id = id })
  end,
  refresh = function() require("nowsync.sync").refresh(file()) end,
  ["refresh!"] = function() require("nowsync.sync").refresh_record(file()) end,
  diff = function() require("nowsync.sync").diff(file()) end,
  rename = function(args) require("nowsync.sync").rename(file(), args[1]) end,
  browser = function() require("nowsync.sync").open_in_browser(file()) end,
  start = function() require("nowsync.bridge").start() end,
  stop = function() require("nowsync.bridge").stop() end,
  restart = function() require("nowsync.bridge").restart() end,
  toggle = function() require("nowsync.bridge").toggle() end,
  status = function() require("nowsync.bridge").context() end,
  types = function() require("nowsync.types").install() end,
  autopush = function()
    local o = require("nowsync.config").options
    o.push_on_save = not o.push_on_save
    vim.notify("nowsync push on save: " .. (o.push_on_save and "ON" or "OFF"))
  end,
  workspace = function() vim.cmd.edit(vim.fn.fnameescape(require("nowsync.config").options.root)) end,
}

function M.command(opts)
  local args = opts.fargs
  local sub = table.remove(args, 1) or "status"
  local fn = subcommands[sub]
  if not fn then
    vim.notify("Unknown :NowSync subcommand: " .. sub, vim.log.levels.ERROR)
    return
  end
  fn(args, opts)
end

function M.complete(arglead, cmdline)
  if cmdline:match("NowSync%s+%S+%s") then return {} end
  local keys = vim.tbl_keys(subcommands)
  table.sort(keys)
  return vim.tbl_filter(function(k) return vim.startswith(k, arglead) end, keys)
end

--- Text for a statusline: connection, instance and queue counts.
function M.statusline() return require("nowsync.status").get() end

function M.setup(opts)
  local config = require("nowsync.config")
  config.setup(opts)
  local o = config.options
  local path = require("nowsync.path")
  local group = vim.api.nvim_create_augroup("nowsync", { clear = true })
  local pattern = o.root .. "/*"

  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    pattern = pattern,
    callback = function(ev) require("nowsync.save").on_write(ev.buf) end,
  })
  vim.api.nvim_create_autocmd("CmdlineLeave", {
    group = group,
    pattern = ":",
    callback = function()
      if not vim.v.event.abort then require("nowsync.save").on_cmdline(vim.fn.getcmdline()) end
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function() require("nowsync.save").on_exit() end,
  })

  local function synced(buf)
    local name = vim.api.nvim_buf_get_name(buf)
    return path.parse(name) or path.background(name)
  end
  vim.api.nvim_create_autocmd({ "BufReadPre", "BufNewFile" }, {
    group = group,
    pattern = pattern,
    callback = function(ev)
      if o.disable_autoformat and synced(ev.buf) then vim.b[ev.buf].editorconfig = false end
    end,
  })
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
    group = group,
    pattern = pattern,
    callback = function(ev)
      if not synced(ev.buf) then return end
      -- keep the last line exactly as the instance has it
      vim.bo[ev.buf].fixendofline = false
      if o.disable_autoformat then vim.b[ev.buf].autoformat = false end
    end,
  })

  if o.auto_start_bridge then
    vim.defer_fn(function() require("nowsync.bridge").start({ quiet = true }) end, 200)
  end
  if o.open_on_push then require("nowsync.watch").start() end
  if o.monitor_external then vim.schedule(function() require("nowsync.monitor").start() end) end
  vim.schedule(function() require("nowsync.queue").restore() end)
end

--- Stop timers and watchers (used by the tests).
function M.teardown()
  pcall(vim.api.nvim_del_augroup_by_name, "nowsync")
  require("nowsync.monitor").stop()
  require("nowsync.watch").stop()
  require("nowsync.queue").teardown()
  require("nowsync.save").teardown()
end

return M
