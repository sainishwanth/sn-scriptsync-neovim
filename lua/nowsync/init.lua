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
  ["compare-edit"] = function() require("nowsync.compare").toggle() end,
  rename = function(args) require("nowsync.sync").rename(file(), args[1]) end,
  browser = function() require("nowsync.sync").open_in_browser(file()) end,
  queue = function() require("nowsync.queue_view").open() end,
  sync = function() require("nowsync.queue").sync_all() end,
  clear = function() require("nowsync.queue_view").clear() end,
  pause = function() require("nowsync.queue_view").pause() end,
  start = function() require("nowsync.bridge").start() end,
  stop = function() require("nowsync.bridge").stop() end,
  restart = function() require("nowsync.bridge").restart() end,
  toggle = function() require("nowsync.bridge").toggle() end,
  status = function() require("nowsync.bridge").context() end,
  lint = function() require("nowsync.lint").toggle() end,
  types = function() require("nowsync.types").install() end,
  autopush = function()
    local o = require("nowsync.config").options
    o.push_on_save = not o.push_on_save
    vim.notify("nowsync push on save: " .. (o.push_on_save and "ON" or "OFF"))
  end,
  workspace = function() vim.cmd.edit(vim.fn.fnameescape(require("nowsync.config").options.root)) end,
  -- records
  new = function(args) require("nowsync.create").new(args[1], args[2], args[3]) end,
  create = function(args) require("nowsync.create").create(table.concat(args, " ")) end,
  scope = function(args) require("nowsync.scope").load(args[1], args[2]) end,
  ["scope!"] = function(args) require("nowsync.scope").load(args[1], args[2], { empty = true }) end,
  tree = function(args) require("nowsync.scope").tree(args[1]) end,
  files = function() require("nowsync.scope").files() end,
  search = function(args) require("nowsync.tools").search(args) end,
  switch = function(args) require("nowsync.tools").switch(args[1], table.concat(vim.list_slice(args, 2), " ")) end,
  query = function(args) require("nowsync.records").query(args) end,
  logs = function(args) require("nowsync.logs").open(args) end,
  record = function(args) require("nowsync.records").command(args) end,
  batch = function(args) require("nowsync.records").batch(args) end,
  attachments = function(args) require("nowsync.records").attachments_command(args) end,
  attach = function(args) require("nowsync.records").attach(table.concat(args, " ")) end,
  app = function(args) require("nowsync.records").app_command(args) end,
  table = function(args) require("nowsync.records").table_command(args) end,
  analyze = function(args) require("nowsync.records").analyze(args[1], args[2]) end,
  rest = function(args) require("nowsync.records").rest(args) end,
  -- the browser
  form = function(args) require("nowsync.browser").command(args) end,
  grab = function() require("nowsync.browser").grab() end,
  go = function(args) require("nowsync.browser").go(args[1]) end,
  preview = function() require("nowsync.browser").preview() end,
  ["preview!"] = function() require("nowsync.browser").preview(true) end,
  -- background scripts
  bg = function(_, opts) require("nowsync.script").new(opts) end,
  ["bg!"] = function(_, opts) require("nowsync.script").new(opts, true) end,
  run = function(_, opts) require("nowsync.script").run(opts) end,
  output = function() require("nowsync.script").output() end,
  -- names and typings
  metadata = function() require("nowsync.metadata").load() end,
  schema = function(args) require("nowsync.metadata").schema(args[1]) end,
  ["schema!"] = function(args) require("nowsync.metadata").schema(args[1], true) end,
  snippet = function(args) require("nowsync.tools").snippet(table.concat(args, " ")) end,
  -- history
  history = function() require("nowsync.history").open(file()) end,
  -- with an instance name: the same record there; without: an earlier version
  compare = function(args)
    if args[1] then return require("nowsync.compare").open(args, false) end
    require("nowsync.history").compare(file())
  end,
  ["compare!"] = function(args) require("nowsync.compare").open(args, true) end,
  source = function() require("nowsync.history").source() end,
  updateset = function(args) require("nowsync.updateset").open(table.concat(args, " ")) end,
  ["updateset!"] = function() require("nowsync.updateset").compare() end,
  -- NOW SDK apps
  sdk = function(args) require("nowsync.sdk").command(args) end,
  -- the rest
  screenshot = function(args) require("nowsync.tools").screenshot(args[1]) end,
  agent = function(args)
    if args[1] == "install" then return require("nowsync.agent").install(true) end
    require("nowsync.agent").copy()
  end,
  info = function() require("nowsync.tools").info() end,
}

-- completion of the second word
local function targets() return require("nowsync.compare").targets() end
local arguments = {
  compare = targets,
  ["compare!"] = targets,
  sdk = function() return require("nowsync.sdk").actions end,
  switch = function() return { "updateset", "application", "domain" } end,
  record = function() return { "new", "delete" } end,
  batch = function() return { "create", "update" } end,
  app = function() return { "new" } end,
  table = function() return { "new", "column" } end,
  form = function() return { "set", "action" } end,
  analyze = function() return { "table", "catalog_item" } end,
  agent = function() return { "install" } end,
  snippet = function() return vim.tbl_keys(require("nowsync.tools").JELLY) end,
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
  local sub, rest = cmdline:match("NowSync%s+(%S+)%s+(.*)$")
  local keys
  if not sub then
    keys = vim.tbl_keys(subcommands)
  elseif sub == "logs" then
    keys = { "source=", "level=error", "level=warn", "level=info", "since=", "limit=" }
  elseif arguments[sub] and not rest:find("%s") then
    keys = vim.list_slice(arguments[sub]())
  else
    return {}
  end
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
  require("nowsync.lint").setup(group, o.lint)

  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    pattern = pattern,
    callback = function(ev) require("nowsync.save").on_write(ev.buf, ev.match) end,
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
      if o.conflict_check then require("nowsync.known").opened(vim.api.nvim_buf_get_name(ev.buf)) end
      -- keep the last line exactly as the instance has it
      vim.bo[ev.buf].fixendofline = false
      if o.disable_autoformat then vim.b[ev.buf].autoformat = false end
      if ev.file:match("%.js$") and vim.bo[ev.buf].completefunc == "" then
        vim.bo[ev.buf].completefunc = "v:lua.require'nowsync.metadata'.completefunc"
      end
    end,
  })

  if o.auto_start_bridge then
    vim.defer_fn(function() require("nowsync.bridge").start({ quiet = true }) end, 200)
  end
  if o.open_on_push or o.conflict_check then require("nowsync.watch").start() end
  if o.monitor_external then vim.schedule(function() require("nowsync.monitor").start() end) end
  if o.context_menu then require("nowsync.menu").setup(group) end
  if o.agent_instructions then vim.schedule(function() require("nowsync.agent").install() end) end
  vim.schedule(function() require("nowsync.queue").restore() end)
end

--- Stop timers and watchers (used by the tests).
function M.teardown()
  require("nowsync.lint").teardown()
  pcall(vim.api.nvim_del_augroup_by_name, "nowsync")
  require("nowsync.monitor").stop()
  require("nowsync.watch").stop()
  require("nowsync.queue").teardown()
  require("nowsync.save").teardown()
  require("nowsync.browser").teardown()
  require("nowsync.menu").clear()
end

return M
