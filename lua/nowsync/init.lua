local M = {}

local subcommands = {
  push = function() require("nowsync.sync").push(vim.api.nvim_buf_get_name(0)) end,
  ["push!"] = function() require("nowsync.sync").push(vim.api.nvim_buf_get_name(0), { force = true }) end,
  pull = function(args)
    if not args[1] then
      vim.notify("Usage: :NowSync pull <table> [encoded query]", vim.log.levels.WARN)
      return
    end
    require("nowsync.sync").pull(args[1], table.concat(vim.list_slice(args, 2), " "))
  end,
  refresh = function() require("nowsync.sync").refresh(vim.api.nvim_buf_get_name(0)) end,
  browser = function() require("nowsync.sync").open_in_browser(vim.api.nvim_buf_get_name(0)) end,
  start = function() require("nowsync.bridge").start() end,
  stop = function() require("nowsync.bridge").stop() end,
  restart = function() require("nowsync.bridge").restart() end,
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
  fn(args)
end

function M.complete(arglead, cmdline)
  if cmdline:match("^%s*NowSync%s+%S+%s") then return {} end
  local keys = vim.tbl_keys(subcommands)
  table.sort(keys)
  return vim.tbl_filter(function(k) return k:find("^" .. vim.pesc(arglead)) end, keys)
end

function M.setup(opts)
  local config = require("nowsync.config")
  config.setup(opts)
  local o = config.options
  local group = vim.api.nvim_create_augroup("nowsync", { clear = true })

  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    pattern = o.root .. "/*",
    callback = function(ev)
      if not config.options.push_on_save then return end
      local file = vim.api.nvim_buf_get_name(ev.buf)
      if require("nowsync.path").parse(file) then require("nowsync.sync").push(file) end
    end,
  })

  if o.disable_autoformat then
    vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
      group = group,
      pattern = o.root .. "/*",
      callback = function(ev) vim.b[ev.buf].autoformat = false end,
    })
  end

  if o.auto_start_bridge then
    vim.defer_fn(function() require("nowsync.bridge").start({ quiet = true }) end, 200)
  end
  if o.open_on_push then require("nowsync.watch").start() end
end

return M
