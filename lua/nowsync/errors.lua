-- Turns snu error codes into an outcome and a message.
--   failed       refused; nothing was written
--   held         never sent
--   unconfirmed  the write may have happened; must never be retried automatically
--   approval     waiting in the SN Utils helper tab
local M = {}

M.connect = "Click the ScriptSync icon next to any script field, or type /token in the SN Utils slash box, "
  .. "and keep the helper tab open."
local CONNECT = "ServiceNow is not connected. " .. M.connect

local TEXT = {
  E_USER_REJECTED = "rejected in the SN Utils helper tab",
  E_PAUSED = "agents are paused; press Resume in the SN Utils helper tab",
  E_PRO_REQUIRED = "needs SN Utils Pro or Trial",
  E_TOKEN_EXPIRED = "the session expired. " .. M.connect,
  E_UNSUPPORTED_HOST = "the SN Utils browser extension is too old for this; update it",
  E_SCREENSHOT_PERMISSION = "the browser needs a click on the SN Utils icon in that tab first, then try again",
}

local UNKNOWN_OUTCOME = { E_VERIFY_FAILED = true, E_TIMEOUT = true, E_NETWORK_ERROR = true }

--- @param opts table|nil { write = true when the command changes the instance }
--- @return table { state, code, text, review_id? }
function M.describe(data, res, opts)
  opts = opts or {}
  data = type(data) == "table" and data or {}
  local code = data.code
  local details = type(data.details) == "table" and data.details or {}
  local raw = data.error or (res and (res.stderr ~= "" and res.stderr or res.stdout)) or ""
  raw = vim.trim(tostring(raw))
  local out = { state = "failed", code = code, details = details, text = TEXT[code] or raw }

  if code == "E_REVIEW_PENDING" then
    out.state, out.review_id = "approval", details.reviewId
    out.text = "waiting for approval in the SN Utils helper tab"
  elseif code == "E_BROWSER_DISCONNECTED" then
    out.text = CONNECT
    -- With guidance snu never sent the request; otherwise the helper went away while it was running.
    if details.guidance then
      out.state = "held"
    elseif opts.write then
      out.state = "unconfirmed"
      out.text = "the helper tab disconnected before answering. " .. CONNECT
    end
  elseif code == "E_TOKEN_EXPIRED" or code == "E_NOT_CONNECTED" or code == "E_NO_SESSION"
    or code == "E_INSTANCE_NOT_CONNECTED" or (code == "E_COMMAND_FAILED" and raw == "Missing instance URL or authentication token")
    or (code == "E_ACL" and raw:lower() == "user not authenticated") then
    out.state, out.text = "held", TEXT[code] or CONNECT
  elseif code == "E_DISABLED" then
    if details.source == "host" then
      out.text = ("the snu bridge does not allow this. To allow it: `snu permissions set %s on`, then restart the bridge")
        :format(details.gate or "<gate>")
    else
      out.text = ("this instance does not allow it (%s); see Agent Access in the SN Utils helper tab")
        :format(details.gate or "permission")
    end
  elseif code == "E_USER_REJECTED" and details.userFeedback then
    out.text = TEXT[code] .. ": " .. tostring(details.userFeedback)
  elseif code == "E_ACL" then
    out.text = raw .. " (check the application scope selected in the browser)"
  elseif code == "E_VERIFY_FAILED" then
    out.state = "unconfirmed"
    out.text = "the write was accepted but the read-back did not match"
      .. (details.reason and " (" .. details.reason .. ")" or "")
  elseif opts.write and (UNKNOWN_OUTCOME[code] or (not code and res and res.code ~= 0)) then
    out.state = "unconfirmed"
    if code == "E_TIMEOUT" then out.text = "no answer in time; it may still have run" end
  end
  return out
end

--- Show an error for a command that is not a queued push.
function M.notify(what, data, res, opts)
  local e = M.describe(data, res, opts)
  local util = require("nowsync.util")
  if e.state == "unconfirmed" then
    util.warn(("%s: not confirmed, %s. Check the instance before trying again."):format(what, e.text))
  else
    util.error(("%s failed%s: %s"):format(what, e.code and " (" .. e.code .. ")" or "", e.text))
  end
  return e
end

--- Follow a reviewed write until it is decided. The write itself is never sent again.
--- cb(ok, data, res)
function M.await_review(review_id, cb, opts)
  opts = opts or {}
  local util = require("nowsync.util")
  if not require("nowsync.path").valid_id(review_id) then
    return cb(false, { code = "E_TIMEOUT", error = "no review id returned" }, { code = 1 })
  end
  local deadline = vim.uv.now() + (opts.timeout or 30 * 60 * 1000)
  local function poll()
    util.snu({ "review", "result", review_id, "--wait", "55", "--json" }, {}, function(ok, data, res)
      if opts.cancelled and opts.cancelled() then return end
      if not ok and data and data.code == "E_REVIEW_PENDING" then
        if vim.uv.now() < deadline then return vim.defer_fn(poll, 200) end
        return cb(false, { code = "E_TIMEOUT", error = "still waiting for approval" }, res)
      end
      -- A lost review result says nothing about the write itself.
      if not ok and data and data.code == "E_NOT_FOUND" then
        data = { code = "E_TIMEOUT", error = "the review result expired" }
      end
      cb(ok, data, res)
    end)
  end
  poll()
end

--- Run a snu write and, when it needs approval, wait for the decision.
function M.run_reviewed(what, args, opts, cb)
  local util = require("nowsync.util")
  util.snu(args, opts, function(ok, data, res)
    if ok then return cb(true, data, res) end
    local e = M.describe(data, res, { write = true })
    if e.state ~= "approval" then return cb(false, data, res) end
    util.warn(what .. " is " .. e.text .. ".")
    M.await_review(e.review_id, cb)
  end)
end

return M
