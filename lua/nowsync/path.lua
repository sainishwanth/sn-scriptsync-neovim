-- Maps workspace files to ServiceNow records, using the layout SN Utils / snu write:
--   <root>/<instance>/<scope>/<table>/<name>.<field>.<ext>
--   <root>/<instance>/<scope>/<table>/<name>/<field>.<ext>   (folder tables, e.g. sp_widget)
-- and <table>/_map.json  { "<name>": "<sys_id>" }.
local M = {}

M.FOLDER_TABLES = { sp_widget = true, sp_header_footer = true, sys_ui_page = true }

---@return table|nil info { instance, scope, table, name, field, map }
function M.parse(path, root)
  root = vim.fs.normalize(root or require("nowsync.config").options.root)
  path = vim.fs.normalize(path)
  if path:sub(1, #root + 1) ~= root .. "/" then return nil end
  local rel = path:sub(#root + 2)
  local inst, scope, tbl, rest = rel:match("^([^/]+)/([^/]+)/([^/]+)/(.+)$")
  if not rest then return nil end
  local name, field
  if M.FOLDER_TABLES[tbl] then
    name, field = rest:match("^([^/]+)/([^/]+)%.[^./]+$")
  else
    if rest:find("/") then return nil end
    -- snu replaces dots in names with "-", so name and field contain no dots
    name, field = rest:match("^([^.]+)%.([^.]+)%.[^.]+$")
  end
  if not (name and field) then return nil end
  if name:sub(1, 1) == "_" and field == "json" then return nil end -- _map.json etc.
  return {
    instance = inst,
    scope = scope,
    table = tbl,
    name = name,
    field = field,
    map = table.concat({ root, inst, scope, tbl, "_map.json" }, "/"),
  }
end

function M.sys_id(info)
  local map = require("nowsync.util").read_json(info.map)
  return type(map) == "table" and map[info.name] or nil
end

function M.is_safe_instance(instance)
  local pats = require("nowsync.config").options.safe_instance_patterns
  if pats == false then return true end
  local name = instance:lower()
  for _, p in ipairs(pats or {}) do
    if name:match(p) then return true end
  end
  return false
end

return M
