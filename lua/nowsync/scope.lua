-- Load an application scope and browse it.
local util = require("nowsync.util")
local path = require("nowsync.path")
local errors = require("nowsync.errors")
local view = require("nowsync.view")
local sync = require("nowsync.sync")
local known = require("nowsync.known")

local M = {}

local loading = false

local function cfg() return require("nowsync.config").options end

local function cache_file(inst, scope)
  return vim.fs.joinpath(vim.fn.stdpath("cache"), "nowsync", inst, "scope-" .. scope .. ".json")
end

--- Local file for a record field, wherever its scope folder is.
function M.find_local(inst, tbl, sys_id, field)
  for _, map_file in ipairs(vim.fn.glob(("%s/%s/*/%s/_map.json"):format(cfg().root, inst, tbl), true, true)) do
    for name, id in pairs(util.read_json(map_file) or {}) do
      if id == sys_id then
        local dir = vim.fs.dirname(map_file)
        if path.FOLDER_TABLES[tbl] then dir = dir .. "/" .. name end
        local files = {}
        for f, kind in vim.fs.dir(dir) do
          local info = kind == "file" and path.parse(dir .. "/" .. f)
          if info and info.name == name and (not field or info.field == field) then
            table.insert(files, dir .. "/" .. f)
          end
        end
        table.sort(files)
        if #files > 0 then return files[1], files end
      end
    end
  end
end

--- Local files that pulling this record may overwrite. Files mapped to other records are safe: snu picks
--- another name then. Files without a sys_id are not on the instance and may have the record's name.
local function unsent(inst, tbl, sys_id, field)
  local out = {}
  for _, dir in ipairs(vim.fn.glob(("%s/%s/*/%s"):format(cfg().root, inst, tbl), true, true)) do
    dir = vim.fs.normalize(dir)
    local map = util.read_json(dir .. "/_map.json") or {}
    local function consider(file, changed)
      local info = path.parse(file)
      if not info or info.table ~= tbl or (field and info.field ~= field) then return end
      local id = info.sys_id or map[info.name]
      if (changed and id == sys_id) or (not id and (changed or (util.read_file(file) or "") ~= "")) then
        out[file] = true
      end
    end
    for f, kind in vim.fs.dir(dir, { depth = path.FOLDER_TABLES[tbl] and 2 or 1 }) do
      if kind == "file" then consider(dir .. "/" .. f) end
    end
    for _, f in ipairs(sync.at_risk(dir .. "/")) do consider(f, true) end
  end
  local files = vim.tbl_keys(out)
  table.sort(files)
  return files
end

--- Open a record field, pulling it only when there is no local copy.
function M.open_field(inst, tbl, sys_id, field, on_open)
  local file = M.find_local(inst, tbl, sys_id, field)
  local function show(f)
    view.edit(f)
    if on_open then on_open(f) end
  end
  if file then return show(file) end
  if not path.valid_id(sys_id) or not tbl:match("^[%w_]+$") then return end
  local risky = unsent(inst, tbl, sys_id, field)
  if not sync.confirm_overwrite(nil, risky) then return util.warn("Not pulled.") end
  local args = { "pull", tbl, "--sys-id", sys_id }
  if field then vim.list_extend(args, { "--fields", field }) end
  vim.list_extend(args, { "--instance", inst, "--json" })
  sync.run_pull(args, function(ok, data, res)
    if not ok then return errors.notify("Pull", data, res) end
    local files, skipped = sync.pulled_files(data and data.records)
    for _, f in ipairs(files) do
      util.reload(f, vim.tbl_contains(risky, f)) -- edits made since the question are not discarded
      if not util.is_modified(f) then require("nowsync.queue").remove(f) end
    end
    sync.offer_renames(data and data.records)
    if files[1] then return show(files[1]) end
    util.warn(#skipped > 0 and "The field is empty on the instance." or "Nothing to open: no code field came back.")
  end)
end

local function report(data, inst, scope)
  local t = data.totals or {}
  local lines = { ("Loaded %s from %s (%s): %d records, %d files, %d empty, %d unreadable"):format(scope, inst,
    data.outcome or "?", t.records or 0, t.filesWritten or 0, t.skippedEmpty or 0, t.skippedUnreadable or 0) }
  if data.outcome ~= "complete" then
    if data.note then table.insert(lines, data.note) end
    for _, w in ipairs(data.warnings or {}) do table.insert(lines, tostring(w)) end
  end
  if #(data.skippedTables or {}) > 0 then
    table.insert(lines, "Tables without code fields: " .. #data.skippedTables)
  end
  util.notify(table.concat(lines, "\n"), data.outcome ~= "complete" and vim.log.levels.WARN or nil)
end

--- Create files for empty fields so they can be filled in.
local function make_empty(records, skipped)
  for _, f in ipairs(skipped) do
    if not vim.uv.fs_stat(f) then
      util.write_file(f, "")
      known.mark(f)
    end
  end
  for _, r in ipairs(records) do
    for _, f in ipairs(r.files or {}) do
      local file = f.action == "skipped_empty" and util.in_root(f.path)
      local info = file and path.parse(file)
      if info and path.valid_id(r.sys_id) and not path.sys_id(info) then require("nowsync.create").map(info, r.sys_id) end
    end
  end
end

--- app = scope name or application sys_id; folder = scope folder the files land in
local function pull(inst, app, folder, opts)
  local prefix = table.concat({ cfg().root, inst, folder }, "/") .. "/"
  if not sync.confirm_overwrite(prefix) then return end
  if loading then return util.warn("A scope is already being loaded.") end
  loading = true
  util.notify(("Loading %s from %s ..."):format(opts.title or app, inst))
  local args = { "pull-scope", app, "--include-records", "--instance", inst, "--json" }
  if opts.tables then vim.list_extend(args, { "--tables", opts.tables }) end
  sync.run_pull(args, function(ok, data, res)
    loading = false
    if not ok or not data then
      if data and data.code == "E_TIMEOUT" or not data then
        require("nowsync.monitor").expect_writes(prefix, 15 * 60 * 1000)
        return util.warn(("No answer in time. The bridge may still be writing files for %s; don't start it again right "
          .. "away. Large scopes load better in parts: :NowSync scope %s <table>,<table>"):format(app, app))
      end
      return errors.notify("Load scope", data, res)
    end
    local records = {}
    for _, t in ipairs(data.tables or {}) do vim.list_extend(records, t.records or {}) end
    local _, skipped = sync.pulled_files(records)
    -- without --include-records support there is no file list: take what is on disk as the baseline
    if #records == 0 then
      for _, f in ipairs(vim.fn.glob(prefix .. "**/*", true, true)) do
        if path.parse(f) then known.mark(f) end
      end
    end
    if opts.empty then make_empty(records, skipped) end
    local empties = {}
    if not opts.empty then
      for _, r in ipairs(records) do
        for _, f in ipairs(r.files or {}) do
          if f.action == "skipped_empty" then empties[f.path] = r.sys_id end
        end
      end
    end
    util.write_file(cache_file(inst, folder), vim.json.encode({ empties = empties }))
    pcall(vim.cmd.checktime)
    report(data, inst, opts.title or app)
    sync.offer_renames(records)
    view.refresh("tree")
  end)
end

local function pick_global_app(inst, opts)
  util.snu({ "query", "sys_scope", "scope=global^sys_class_name=sys_app^ORDERBYname", "--fields", "sys_id,name", "--limit",
    "500", "--no-links", "--instance", inst, "--json" }, {}, function(ok, data, res)
    if not ok then return errors.notify("Listing applications", data, res) end
    local apps = data and data.records or {}
    if #apps == 0 then return util.warn("No custom applications in Global on " .. inst .. ".") end
    vim.ui.select(apps, { prompt = "Application in Global", format_item = function(a) return a.name end }, function(a)
      if a and path.valid_id(a.sys_id) then
        pull(inst, a.sys_id, "global", vim.tbl_extend("force", opts, { title = a.name }))
      end
    end)
  end)
end

--- All of Global is never loaded: use the application that owns the current record, or ask.
local function load_global(inst, opts, file)
  local info = path.parse(file)
  local id = info and path.sys_id(info)
  if not id or info.instance ~= inst then return pick_global_app(inst, opts) end
  util.snu({ "record", "get", info.table, id, "--fields", "sys_scope", "--instance", inst, "--json" }, {}, function(ok, data)
    local scope = ok and data and type(data.record) == "table" and data.record.sys_scope
    if type(scope) == "table" then scope = scope.value end
    if type(scope) ~= "string" or not scope:match("^%x+$") or #scope ~= 32 then return pick_global_app(inst, opts) end
    util.snu({ "query", "sys_scope", ("sys_id=%s^scope=global^sys_class_name=sys_app"):format(scope), "--fields",
      "sys_id,name", "--limit", "1", "--no-links", "--instance", inst, "--json" }, {}, function(ok2, d2)
      local app = ok2 and d2 and d2.records and d2.records[1]
      if not app then return pick_global_app(inst, opts) end
      pull(inst, scope, "global", vim.tbl_extend("force", opts, { title = app.name }))
    end)
  end)
end

--- :NowSync scope [scope] [table,table]. opts.empty also makes files for empty fields.
function M.load(scope, tables, opts)
  opts = vim.tbl_extend("force", opts or {}, { tables = tables })
  if tables and not tables:match("^[%w_,]+$") then return util.warn("Tables are given as a,b,c.") end
  local file = vim.api.nvim_buf_get_name(0)
  local ctx = path.context(file)
  require("nowsync.instance").require(function(inst)
    local function go(s)
      if not s or s == "" then return end
      if s == "global" then return load_global(inst, opts, file) end
      if not s:match("^%w[%w_]*$") then return util.warn("Not a scope: " .. s) end
      pull(inst, s, s, opts)
    end
    scope = scope or ctx.scope
    if scope then return go(scope) end
    vim.ui.input({ prompt = "Application scope: " }, go)
  end)
end

-- tree ---------------------------------------------------------------------------------------------

local tree = { open = {} }

--- { table = { record = { files = {...}, empty = { path -> sys_id } } } } from the workspace folder.
function M.scan(inst, scope)
  local base = table.concat({ cfg().root, inst, scope }, "/")
  local out = {}
  local function add(file, key, value)
    local info = path.parse(file)
    if not info or info.table == "sp_ng_template" and info.sys_id then return end
    out[info.table] = out[info.table] or {}
    local rec = out[info.table][info.name] or { files = {}, empty = {} }
    out[info.table][info.name] = rec
    if key == "file" then table.insert(rec.files, file) else rec.empty[file] = value end
  end
  for _, f in ipairs(vim.fn.sort(vim.fn.glob(base .. "/*/*", true, true))) do
    if vim.fn.isdirectory(f) == 1 then
      for _, g in ipairs(vim.fn.sort(vim.fn.glob(f .. "/*", true, true))) do
        if vim.fn.isdirectory(g) == 0 then add(g, "file") end
      end
    else
      add(f, "file")
    end
  end
  for rel, id in pairs((util.read_json(cache_file(inst, scope)) or {}).empties or {}) do
    local file = util.in_root(rel)
    if file and not vim.uv.fs_stat(file) then add(file, "empty", id) end
  end
  return out
end

local function sorted(t)
  local k = vim.tbl_keys(t)
  table.sort(k)
  return k
end

local function render_tree(add)
  add(tree.inst .. " / " .. tree.scope, nil, "Title")
  view.hint(add, "<CR> open  L load")
  local data = M.scan(tree.inst, tree.scope)
  if not next(data) then return add("No files yet. Press L to load the scope.") end
  for _, tbl in ipairs(sorted(data)) do
    local recs = sorted(data[tbl])
    local open = tree.open[tbl]
    add(("%s %s (%d)"):format(open and "▾" or "▸", tbl, #recs), { toggle = tbl }, "Directory")
    for _, name in ipairs(open and recs or {}) do
      local rec, key = data[tbl][name], tbl .. "/" .. name
      add(("  %s %s"):format(tree.open[key] and "▾" or "▸", name), { toggle = key, file = rec.files[1] })
      if tree.open[key] then
        for _, f in ipairs(rec.files) do
          local queued = require("nowsync.queue").get(f)
          add("      " .. path.parse(f).field .. (queued and "  [" .. queued.state .. "]" or ""), { file = f, leaf = true })
        end
        for _, f in ipairs(sorted(rec.empty)) do
          add("      " .. path.parse(f).field .. "  (empty)", { fetch = path.parse(f), id = rec.empty[f] }, "Comment")
        end
      end
    end
  end
end

function M.tree(scope)
  local ctx = path.context(vim.api.nvim_buf_get_name(0))
  require("nowsync.instance").require(function(inst)
    local function go(s)
      if not s or s == "" then return end
      tree.inst, tree.scope = inst, s
      view.open("tree", {
        render = render_tree,
        side = true,
        event = "NowSyncQueue",
        keys = {
          ["<CR>"] = { function(it)
            if not it then return end
            if it.toggle then
              tree.open[it.toggle] = not tree.open[it.toggle]
              view.refresh("tree")
            elseif it.leaf then
              view.edit(it.file)
            elseif it.fetch then
              M.open_field(tree.inst, it.fetch.table, it.id, it.fetch.field)
            end
          end, "open file / fold" },
          o = { function(it) if it and it.file then sync.open_in_browser(it.file) end end, "open record in the browser" },
          L = { function() M.load(tree.scope) end, "load this scope from the instance" },
          R = { function() view.refresh("tree") end, "redraw" },
        },
      })
      vim.b.nowsync_instance = inst
    end
    if scope or ctx.scope then return go(scope or ctx.scope) end
    local scopes = {}
    for name, kind in vim.fs.dir(cfg().root .. "/" .. inst) do
      if kind == "directory" and not name:match("^[._]") then table.insert(scopes, name) end
    end
    table.sort(scopes)
    vim.ui.select(scopes, { prompt = "Scope" }, go)
  end)
end

--- Pick any synced file of the instance.
function M.files()
  require("nowsync.instance").require(function(inst)
    local base = cfg().root .. "/" .. inst .. "/"
    local files = vim.tbl_filter(function(f) return path.parse(f) ~= nil end, vim.fn.glob(base .. "**/*", true, true))
    if #files == 0 then return util.warn("No synced files for " .. inst .. ".") end
    vim.ui.select(files, { prompt = "Synced files", format_item = function(f) return f:sub(#base + 1) end }, function(f)
      if f then util.edit(f) end
    end)
  end)
end

function M.teardown() tree, loading = { open = {} }, false end

return M
