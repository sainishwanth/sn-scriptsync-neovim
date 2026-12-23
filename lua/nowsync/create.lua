-- Create a record from local files.
--   :NowSync new <table> <name> [field]   starts the local file(s), nothing is sent
--   :NowSync create [name]                creates the record on the instance from the current file
local util = require("nowsync.util")
local path = require("nowsync.path")
local errors = require("nowsync.errors")
local guard = require("nowsync.guard")
local known = require("nowsync.known")

local M = {}

local NO_SCOPE = { no_scope = true, unknown_scope = true }
local EXT = { css = "scss", template = "html", html = "html", link = "js", condition = "js", xml = "xml", message_html = "html" }
local STARTERS = {
  sp_widget = {
    ["template.html"] = "<div>\n</div>",
    ["css.scss"] = "",
    ["client_script.js"] = "api.controller = function() {\n  var c = this;\n};",
    ["script.js"] = "(function() {\n})();",
  },
  sp_header_footer = {
    ["template.html"] = "<div>\n</div>",
    ["css.scss"] = "",
    ["client_script.js"] = "api.controller = function() {\n  var c = this;\n};",
    ["script.js"] = "(function() {\n})();",
  },
  sys_ui_page = { ["html.xml"] = "", ["client_script.js"] = "", ["processing_script.js"] = "" },
}

local busy = {}

function M.new(tbl, name, field)
  if not tbl or not name or not tbl:match("^[%w_]+$") then
    return util.warn("Usage: :NowSync new <table> <name> [field]")
  end
  local local_name = util.file_name(name)
  if local_name == "" or local_name:match("^[._]") then return util.warn("Not a usable name: " .. name) end
  field = field or "script"
  if not field:match("^[%w_]+$") then return util.warn("Not a field name: " .. field) end
  local ctx = path.context(vim.api.nvim_buf_get_name(0))

  local function make(inst, scope)
    if not util.is_segment(scope) or NO_SCOPE[scope] then return util.warn("Not a scope: " .. tostring(scope)) end
    local dir = table.concat({ require("nowsync.config").options.root, inst, scope, tbl }, "/")
    local map = util.read_json(dir .. "/_map.json") or {}
    if map[local_name] then return util.warn(local_name .. " already exists here; open its file instead.") end
    local files = {}
    if path.FOLDER_TABLES[tbl] then
      for f, text in pairs(STARTERS[tbl]) do files[dir .. "/" .. local_name .. "/" .. f] = text end
    else
      files[("%s/%s.%s.%s"):format(dir, local_name, field, EXT[field] or "js")] = ""
    end
    local names = vim.tbl_keys(files)
    table.sort(names)
    for _, f in ipairs(names) do
      if not vim.uv.fs_stat(f) then
        util.write_file(f, files[f])
        known.mark(f)
      end
    end
    util.edit(names[1])
    util.notify("Local file only. :NowSync create makes the record on " .. inst .. ".")
  end

  require("nowsync.instance").require(function(inst)
    if ctx.scope then return make(inst, ctx.scope) end
    vim.ui.input({ prompt = "Application scope: ", default = "global" }, function(scope)
      if scope and scope ~= "" then make(inst, scope) end
    end)
  end)
end

--- Local field files of the record that `file` belongs to: field -> { file, content }
local function collect(info, file)
  if not path.FOLDER_TABLES[info.table] then
    return { [info.field] = { file = file, content = util.read_file(file) or "" } }
  end
  local out = {}
  for name in vim.fs.dir(vim.fs.dirname(file)) do
    local f = vim.fs.dirname(file) .. "/" .. name
    local i = path.parse(f)
    if i and i.table == info.table then out[i.field] = { file = f, content = util.read_file(f) or "" } end
  end
  return out
end

local function find_record(info, name, cb)
  util.snu({ "query", info.table, ("name=%s^sys_scope.scope=%s"):format(name, info.scope), "--fields", "sys_id,name",
    "--limit", "1", "--no-links", "--instance", info.instance, "--json" }, {}, function(ok, data, res)
    if not ok or type(data) ~= "table" or type(data.records) ~= "table" then
      return cb(false, data, res)
    end
    cb(true, data.records[1])
  end)
end

--- Defaults from <table>/structure.json, a column cache other SN Utils tools may have written.
local function cached_defaults(info)
  local out = {}
  local s = util.read_json(vim.fs.dirname(info.map) .. "/structure.json")
  for name, col in pairs(type(s) == "table" and type(s.columns) == "table" and s.columns or {}) do
    out[name] = require("nowsync.records").literal_default(type(col) == "table" and (col.default_value or col.default))
  end
  return out
end

--- Ask for the mandatory columns the local files don't hold. cb(values), or cb(nil) when the user stops.
local function ask_mandatory(info, fields, cb)
  require("nowsync.records").mandatory(info.instance, info.table, function(names, defaults)
    defaults = vim.tbl_extend("force", defaults, cached_defaults(info))
    names = vim.tbl_filter(function(n) return n ~= "name" and not fields[n] end, names)
    local values = {}
    local function ask(i)
      local n = names[i]
      if not n then return cb(values) end
      vim.ui.input({ prompt = n .. " (mandatory): ", default = defaults[n] }, function(v)
        if v == nil then return cb(nil) end
        if v ~= "" then values[n] = v end -- the instance decides whether it accepts an empty one
        ask(i + 1)
      end)
    end
    ask(1)
  end)
end

--- Add name -> sys_id to _map.json. Re-read first: the bridge writes this file too.
function M.map(info, sys_id)
  local map = util.read_json(info.map) or {}
  if map[info.name] and map[info.name] ~= sys_id then return false end
  map[info.name] = sys_id
  return util.write_file(info.map, util.encode_map(map), true)
end

function M.create(name)
  local file = vim.fs.normalize(vim.api.nvim_buf_get_name(0))
  local info, why = path.parse(file)
  if not info or path.is_variable(info) or info.sys_id then
    return util.warn(why or "Not a file a record can be made from. Start one with :NowSync new <table> <name>.")
  end
  if NO_SCOPE[info.scope] then return util.warn("The scope folder '" .. info.scope .. "' is not a real scope.") end
  if path.sys_id(info) then return util.warn(path.label(info) .. " already has a record; use :NowSync push.") end
  if name == nil or name == "" then name = info.name end
  if name:find("[%^%c]") or vim.startswith(name, "-") then return util.warn("This name can't be used: " .. name) end
  local key = info.map .. "|" .. info.name
  if busy[key] then return util.warn("Already creating " .. info.name .. ".") end
  if vim.bo.modified then
    require("nowsync.save").skip(file)
    vim.cmd.write()
  end

  local fields = collect(info, file)
  busy[key] = true
  local function finish() busy[key] = nil end

  find_record(info, name, function(ok, rec, res)
    if not ok then
      finish()
      return errors.notify("Checking the name", rec, res)
    end
    if rec then
      finish()
      return util.warn(("%s '%s' already exists in %s on %s. Pull it with :NowSync pull %s sys_id=%s"):format(info.table,
        name, info.scope, info.instance, info.table, tostring(rec.sys_id)))
    end
    ask_mandatory(info, fields, function(values)
      if not values then
        finish()
        return util.warn("Not created.")
      end
      if not guard.confirm(info.instance, ("Create %s '%s' in scope %s"):format(info.table, name, info.scope),
        { always = true, on = true }) then
        finish()
        return util.warn("Not created.")
      end

      local body = values
      for f, v in pairs(fields) do body[f] = v.content end
      local tmp = vim.fn.tempname() .. ".json"
      util.write_file(tmp, vim.json.encode(body))
      errors.run_reviewed("Creating " .. name, { "artifact", "create", info.table, name, "--file", tmp, "--scope", info.scope,
        "--instance", info.instance, "--json" }, {}, function(created, data, cres)
        os.remove(tmp)
        finish()
        if not created then
          local e = errors.notify("Create", data, cres, { write = true })
          if e.state == "unconfirmed" then util.warn("Running :NowSync create again checks first whether it exists.") end
          return
        end
        local function done(id)
          id = path.valid_id(id)
          if not id then
            return util.warn("Created, but no sys_id came back. Get it with :NowSync pull " .. info.table .. " name=" .. name)
          end
          if not M.map(info, id) then
            return util.error("Created as " .. id .. ", but _map.json already uses this name for another record.")
          end
          local queue = require("nowsync.queue")
          for _, v in pairs(fields) do
            queue.remove(v.file)
            known.synced(v.file, util.hash(v.content), v.content)
            if util.read_file(v.file) ~= v.content then
              queue.add(v.file, { held = true, reason = "changed while the record was being created" })
            end
          end
          util.notify(("Created %s '%s' on %s"):format(info.table, name, info.instance))
        end
        local id = type(data) == "table" and (data.sys_id or (type(data.record) == "table" and data.record.sys_id))
        if id then return done(id) end
        find_record(info, name, function(found, r) done(found and r and r.sys_id) end)
      end)
    end)
  end)
end

return M
