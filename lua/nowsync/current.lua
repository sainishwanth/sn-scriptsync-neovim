-- Browser selection per instance. Only the statusline uses a cached answer.
local util = require("nowsync.util")
local path = require("nowsync.path")
local M = {}
local cache, allowed, warned = {}, {}, false
local TTL = 60000

-- known = an earlier answer; when the same safe set is still selected, its details are reused, so an ordinary
-- save costs one small read. The application is the one the set belongs to: ServiceNow's own preference for it
-- (apps.current_app) is not updated by `snu switch application`, although the session has switched.
local function read(inst, cb, known)
  local query = "user=javascript:gs.getUserID()^name=sys_update_set"
  util.snu({ "query", "sys_user_preference", query, "--fields", "name,value", "--limit", "1",
    "--no-links", "--instance", inst, "--json" }, { background = true }, function(ok, d)
    local r = ok and d and d.success ~= false and type(d.records) == "table" and d.records[1]
    local id = type(r) == "table" and path.valid_id(r.value)
    if known and id and known.id == id and known.risk == false and vim.uv.now() - known.read < TTL then
      return cb(known)
    end
    local s = { read = vim.uv.now() }
    if not id then return cb(s) end
    local args = { "record", "get", "sys_update_set", id, "--fields",
      "name,state,is_default,application.name,application.scope", "--instance", inst, "--json" }
    util.snu(args, { background = true }, function(ok2, d2)
      local set = ok2 and d2 and d2.success ~= false and type(d2.record) == "table" and d2.record or {}
      local flag = tostring(set.is_default)
      if type(set.state) == "string" and set.state ~= "" and (flag == "true" or flag == "false") then
        s.id, s.state, s.default = id, set.state, flag == "true"
        s.name = type(set.name) == "string" and set.name or id
        s.risk = s.default or s.state ~= "in progress"
        local app, scope = set["application.name"], set["application.scope"]
        s.app, s.scope = type(app) == "string" and app or nil, type(scope) == "string" and scope or nil
      end
      cb(s)
    end)
  end)
end

--- full = read everything again: after a switch, or when the user asks.
function M.refresh(inst, cb, full)
  local c = cache[inst] or {}
  cache[inst] = c
  if c.wait then
    if full then c.again = true end
    if cb then table.insert(c.wait, cb) end
    return
  end
  c.wait = { cb }
  local function finish(s)
    if c.again then
      c.again = nil
      return read(inst, finish)
    end
    local wait = c.wait
    c.value, c.time, c.wait = s, vim.uv.now(), nil
    require("nowsync.status").redraw()
    for _, fn in ipairs(wait) do fn(s) end
  end
  read(inst, finish, not full and c.value or nil)
end

function M.unchanged(inst, s)
  local c = cache[inst]
  return c and not c.wait and c.value == s and vim.uv.now() - c.time < TTL
end

function M.label(inst)
  local c = cache[inst] or {}
  cache[inst] = c
  if not c.wait and not c.scheduled and (not c.time or vim.uv.now() - c.time >= TTL) then
    c.scheduled = true
    vim.schedule(function()
      c.scheduled = nil
      if not c.time or vim.uv.now() - c.time >= TTL then M.refresh(inst) end
    end)
  end
  local s = c.value
  if not s or not s.id then return end
  local name = s.name:gsub("%c", " ")
  if vim.fn.strchars(name) > 28 then name = vim.fn.strcharpart(name, 0, 27) .. "…" end
  return (s.risk and "! " or "") .. name
end

function M.reason(inst, s, jobs)
  if not s.id then
    if not warned then
      warned = true
      util.warn("Current update set could not be checked on " .. inst .. ".")
    end
    return
  end
  if not s.risk or allowed[inst .. "/" .. s.id] then return end
  local msg = ("Update set on %s: %s (%s%s)"):format(inst, s.name, s.default and "Default, " or "", s.state)
  for _, j in ipairs(jobs) do
    if s.scope and j.info.scope ~= s.scope then
      return msg .. ". File scope " .. j.info.scope .. " differs from the update set's application "
        .. (s.app or s.scope) .. " [" .. s.scope .. "]"
    end
  end
  return msg
end

function M.ask(inst, s, msg, valid, resume)
  require("nowsync.prompt").select({ "Cancel", "Switch update set", "Save anyway" }, { prompt = msg },
    function(choice)
      if choice == "Switch update set" then
        require("nowsync.tools").switch("updateset", nil, inst)
      elseif choice == "Save anyway" then
        allowed[inst .. "/" .. s.id] = true
        resume()
      end
    end, valid)
end

return M
