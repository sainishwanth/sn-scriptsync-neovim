local util = require("nowsync.util")
local path = require("nowsync.path")
local errors = require("nowsync.errors")
local instance = require("nowsync.instance")

local M = {}

local session = {
  E_BROWSER_DISCONNECTED = true, E_TOKEN_EXPIRED = true, E_UNKNOWN_INSTANCE = true,
  E_INSTANCE_NOT_FOUND = true, E_INSTANCE_UNKNOWN = true, E_INSTANCE_NOT_CONNECTED = true,
  E_NO_INSTANCE = true, E_NO_SESSION = true, E_NOT_CONNECTED = true,
}

function M.connect(info, id, data, res)
  local e = errors.describe(data, res)
  local msg = e.text:lower()
  if not (session[e.code] or msg:find("unknown instance") or msg:find("not connected")
    or msg:find("no session") or msg:find("no token") or msg:find("instance .*not found")
    -- a workspace folder without a live session, a helper tab that blocks the instance, an expired session
    or msg:find("authentication token") or msg:find("unapproved instance") or msg:find("not authenticated")) then
    return false
  end
  local prompt = info.instance .. " needs a session. Open the record there in the browser?\n"
    .. errors.connect .. " Approve the instance in the helper tab "
    .. "the first time, then run the command again.\n"
    .. "The icon also creates a local file for " .. info.instance .. " that :w would push."
  require("nowsync.prompt").select({ "No", "Open" }, { prompt = prompt }, function(choice)
    if choice == "Open" then vim.ui.open(instance.record_url(info, id)) end
  end)
  return true
end

local function match(info, original, cb)
  local prompt = ("Record %s not found on %s. IDs usually match only after an update set, app or clone.\n"
    .. "Look for a different record named %s in %s (%s)?"):format(original, info.instance, info.name,
    info.table, info.scope)
  if vim.fn.confirm(prompt, "&No\n&Search", 1) ~= 2 then return end
  if (info.name .. info.scope):find("[%^%c]") then return util.warn("Can't query this name or scope.") end
  local query = "name=" .. info.name .. "^sys_scope.scope=" .. info.scope
  local args = { "query", info.table, query, "--fields", "sys_id,name", "--no-links", "--instance", info.instance, "--json" }
  util.snu(args, { cwd = require("nowsync.config").options.root }, function(ok, data, res)
    if not ok then
      if not M.connect(info, original, data, res) then errors.notify("Matching record", data, res) end
      return
    end
    local ids = {}
    for _, row in ipairs(data and data.records or {}) do
      if path.valid_id(row.sys_id) and row.sys_id ~= original then table.insert(ids, row.sys_id) end
    end
    if #ids == 0 then return util.warn("No matching record found on " .. info.instance) end
    if #ids == 1 then return cb(ids[1]) end
    vim.ui.select(ids, { prompt = "Choose " .. info.name .. " on " .. info.instance }, function(id)
      if id then cb(id) end
    end)
  end)
end

-- Only the initial lookup may switch records. A save always checks the chosen id.
function M.read(info, id, cb, fallback)
  local function unreadable(acl)
    util.error(path.label(info) .. ": field unreadable on " .. info.instance
      .. (acl and " (ACL)" or " (field missing or access denied)"))
    cb(nil)
  end
  require("nowsync.sync").fetch_field(info, id, info.field, function(value)
    if value == nil then return unreadable() end
    cb(value, id)
  end, function(data, res)
    local e = errors.describe(data, res)
    if M.connect(info, id, data, res) then return cb(nil) end
    if e.code == "E_ACL" then return unreadable(true) end
    if e.code == "E_NOT_FOUND" or e.code == "E_RECORD_NOT_FOUND" or e.text:lower():find("record.*not found") then
      if fallback then return match(info, id, function(other) M.read(info, other, cb) end) end
      util.error("Record " .. id .. " not found on " .. info.instance)
    else
      errors.notify("Reading " .. path.label(info), data, res)
    end
    cb(nil)
  end)
end

return M
