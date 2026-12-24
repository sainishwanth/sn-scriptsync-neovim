-- Maps workspace files to ServiceNow records, using the layout SN Utils / snu write:
--   <root>/<instance>/<scope>/<table>/<name>.<field>.<ext>
--   <root>/<instance>/<scope>/<table>/<name>/<field>.<ext>   (folder tables, e.g. sp_widget)
--   <root>/<instance>/<scope>/sp_widget/<widget>/sp_ng_template/template^<name>^<sys_id>.html
-- and <table>/_map.json  { "<name>": "<sys_id>" }.
local util = require("nowsync.util")
local M = {}

M.FOLDER_TABLES = { sp_widget = true, sp_header_footer = true, sys_ui_page = true }

-- First-level folders that are not instances.
M.NOT_INSTANCES = { node_modules = true, autocomplete = true, agentrules = true, screenshots = true, agent = true }

-- Folders that look like tables but whose files are not fields of a record.
M.NOT_TABLES = {
  background = "Background scripts are run with :NowSync run, not pushed.",
  flow_action_scripts = "Flow action scripts can't be pushed: snu has no command for them. Edit them in the browser.",
}

local function normalize(root, path)
  root = root or require("nowsync.config").options.root
  if util.is_windows() then root = root:gsub("\\", "/") end
  root = vim.fs.normalize(root)
  if util.is_windows() then root = root:gsub("/$", "") end
  path = util.normalize(path, root)
  if path:sub(1, #root + 1) ~= root .. "/" then return root, nil, path end
  return root, path:sub(#root + 2), path
end

--- NOW SDK project that owns `file`, or nil. Field files that have a _map.json between them and the
--- project are ordinary synced files.
function M.sdk_project(file)
  local dir = vim.fs.dirname(vim.fs.normalize(file))
  while dir and dir ~= "" do
    if vim.uv.fs_stat(dir .. "/_map.json") then return nil end
    if vim.uv.fs_stat(dir .. "/now.config.json") then return dir end
    local up = vim.fs.dirname(dir)
    if up == dir then return nil end
    dir = up
  end
end

---@return table|nil info { instance, scope, table, name, field, map, sys_id? }
---@return string|nil reason why the file is not a synced field, when there is something useful to say
function M.parse(path, root)
  local rel
  root, rel, path = normalize(root, path)
  if not rel then return nil end
  for seg in rel:gmatch("[^/]+") do
    if seg:match("^[._]") then return nil end -- _map.json, _test_urls.txt, .snu, ...
  end
  local inst, scope, tbl, rest = rel:match("^([^/]+)/([^/]+)/([^/]+)/(.+)$")
  if not rest or M.NOT_INSTANCES[inst] or scope == "agent" or scope == "attachments" then return nil end
  if M.sdk_project(path) then return nil, "This file belongs to a NOW SDK app; use :NowSync sdk deploy." end
  if M.NOT_TABLES[tbl] then return nil, M.NOT_TABLES[tbl] end

  local info = { instance = inst, scope = scope, table = tbl }
  if M.FOLDER_TABLES[tbl] then
    local tname, tid = rest:match("^[^/]+/sp_ng_template/template%^(.+)%^(%w+)%.html$")
    if tname then
      info.table, info.name, info.field, info.sys_id = "sp_ng_template", tname, "template", tid
    else
      info.name, info.field = rest:match("^([^/]+)/([^/.]+)%.[^./]+$")
    end
  else
    if rest:find("/") then return nil end
    -- snu replaces dots in names with "-", so name and field contain no dots
    info.name, info.field = rest:match("^([^.]+)%.([^.]+)%.[^.]+$")
  end
  if not (info.name and info.field) then return nil end
  info.map = table.concat({ root, inst, scope, tbl, "_map.json" }, "/")
  return info
end

--- Background script location { instance, scope }, or nil.
function M.background(path)
  local _, rel = normalize(nil, path)
  local inst, scope = (rel or ""):match("^([^/]+)/([^/]+)/background/[^/]+$")
  return inst and not M.NOT_INSTANCES[inst] and { instance = inst, scope = scope } or nil
end

--- Instance and scope of any workspace path, record or not.
function M.context(path)
  local _, rel = normalize(nil, path)
  if not rel or M.sdk_project(path) then return {} end
  local inst, rest = rel:match("^([^/]+)/(.*)$")
  if not inst or inst:match("^[._]") or M.NOT_INSTANCES[inst] then return {} end
  return { instance = inst, scope = rest:match("^([^/]+)/") }
end

--- Record ids go on a command line, so anything that is not a plain word is refused.
function M.valid_id(id)
  return type(id) == "string" and id:match("^%w[%w_-]*$") and id or nil
end

function M.sys_id(info)
  if info.sys_id then return M.valid_id(info.sys_id) end
  local map = require("nowsync.util").read_json(info.map)
  return type(map) == "table" and M.valid_id(map[info.name]) or nil
end

--- Flow and ATF inputs; snu has no route to update them.
function M.is_variable(info) return info.field:match("^variable%-") ~= nil end

function M.label(info) return info.table .. "/" .. info.name .. "." .. info.field end

-- English words that end like a test instance.
local NOT_TEST = { "latest", "contest", "protest" }

local function ends_in(name, word)
  if name == word then return true end
  if name:sub(-#word) ~= word then return false end
  for _, w in ipairs(NOT_TEST) do
    if #w > #word and name:sub(-#w) == w then return false end
  end
  return true
end

--- Whether writes may go to this instance without asking. In doubt: no.
--- A plain word in safe_instance_patterns must be the end of the name; digits may follow. "dev" matches
--- acmedev, acme-dev, acmedev2 and dev12345, not devonprod. An entry with any other character is a Lua
--- pattern for the lower-case name.
function M.is_safe_instance(instance)
  local pats = require("nowsync.config").options.safe_instance_patterns
  if pats == false then return true end
  local name = instance:lower()
  local stem = name:gsub("[-_]?%d+$", "")
  for _, p in ipairs(pats or {}) do
    if p:match("^[%w_-]+$") then
      p = p:lower()
      if ends_in(name, p) or ends_in(stem, p) then return true end
    elseif p ~= "" and name:match(p) then
      return true
    end
  end
  return false
end

return M
