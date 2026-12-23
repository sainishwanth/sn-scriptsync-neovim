-- Compares the instance with what was last seen there before a push writes to it.
local util = require("nowsync.util")
local known = require("nowsync.known")
local path = require("nowsync.path")

local M = {}

local function read(batch, cb)
  local info, id = batch[1].info, batch[1].sent.sys_id
  local fields = vim.tbl_map(function(e) return e.info.field end, batch)
  util.snu({ "record", "get", info.table, id, "--fields", table.concat(fields, ","),
    "--instance", info.instance, "--json" },
    { cwd = require("nowsync.config").options.root, background = batch[1].sent.run.auto }, function(ok, data, res)
    if not ok then return cb(nil, require("nowsync.errors").describe(data, res)) end
    if not data or data.success == false or type(data.record) ~= "table" then return cb(nil, "no record returned") end
    cb(data.record)
  end)
end

local function hold(reason) return { state = "held", text = reason, check = true } end

-- nil means send the original snapshot. A comparison alone never advances the baseline.
local function decide(e, value, err)
  if type(value) == "table" then value = value.value end
  if type(value) ~= "string" then
    local reason = type(err) == "table" and err.text or err
    local out = hold("Could not read " .. e.info.field .. " from " .. e.info.instance .. ": " .. (reason or "missing text"))
    out.disconnected = type(err) == "table" and (err.state == "held" or err.code == "E_BROWSER_DISCONNECTED")
    return out
  end
  local remote = known.version(value)
  if remote == known.version(e.sent.content) then
    return { state = "ok", text = " (already there, nothing written)" }
  end
  local approved = e.sent.approved
  if approved then
    if approved == remote then return end
    return hold("Conflict: changed again on " .. e.info.instance)
  end
  local previous = known.previous(e.file, e.sent.sys_id)
  if previous == remote then return end
  local out = hold(previous and "Conflict: changed on " .. e.info.instance
    or "Different on " .. e.info.instance .. ". nowsync does not know what was there before.")
  out.conflict = { value = value, version = remote }
  return out
end

--- Ask about a conflict that is already held in the queue. The question can appear while the user is typing,
--- so it is a list that needs a choice and Enter, not a single-key confirm(). overwrite(version) pushes again.
function M.ask(e, outcome, overwrite, valid)
  local opts = { prompt = path.label(e.info) .. ": " .. outcome.text }
  require("nowsync.prompt").select({ "Cancel", "Show diff", "Overwrite" }, opts,
    function(choice)
      if choice == "Show diff" then
        require("nowsync.diff").open(e.file, outcome.conflict.value, e.info.instance .. " (now)")
      elseif choice == "Overwrite" then
        overwrite(outcome.conflict.version)
      end
    end, valid)
end

--- cb(outcomes): entry -> outcome, for every entry that must not be written.
function M.check(batch, cb)
  read(batch, function(record, err)
    local outcomes = {}
    for _, e in ipairs(batch) do outcomes[e] = decide(e, record and record[e.info.field], err) end
    cb(outcomes)
  end)
end

return M
