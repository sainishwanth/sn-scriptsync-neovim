local util = require("nowsync.util")
local view = require("nowsync.view")
local errors = require("nowsync.errors")

local M = {}

local levels = { info = 0, warn = 1, error = 2 }
local labels = { [0] = "INFO", "WARN", "ERROR", "DEBUG" }
local highlights = { WARN = "DiagnosticWarn", ERROR = "DiagnosticError" }
local units = { m = 1, h = 60, d = 1440 }

local function parse(args)
  local text, opts = {}, { since = "15m", limit = "100" }
  for _, a in ipairs(args) do
    local k, v = a:match("^(%w+)=(.*)$")
    if k == "source" or k == "level" or k == "since" or k == "limit" then
      opts[k] = v
    else
      table.insert(text, a)
    end
  end
  local n, unit = opts.since:match("^(%d+)([mhd])$")
  local minutes = n and tonumber(n) * units[unit]
  if not minutes or minutes < 1 or minutes > 10080 then return util.warn("Use since=1m to 7d (m, h or d).") end
  if not opts.limit:match("^%d+$") or tonumber(opts.limit) < 1 or tonumber(opts.limit) > 1000 then
    return util.warn("Use limit=1 to 1000.")
  end
  if opts.level and not levels[opts.level] then return util.warn("Use level=error, warn or info.") end
  if opts.source == "" then return util.warn("Give a source after source=.") end
  local message = table.concat(text, " ")
  for _, s in ipairs({ message, opts.source }) do
    if s:find("%^") or s:lower():find("javascript%s*:") then
      return util.warn("Log filters cannot contain ^ or javascript: values.")
    end
  end

  -- The instance computes the cutoff, independent of local time and date formats.
  local query = { "sys_created_onRELATIVEGT@minute@ago@" .. minutes }
  if opts.level then table.insert(query, "level=" .. levels[opts.level]) end
  if opts.source then table.insert(query, "source=" .. opts.source) end
  if message ~= "" then table.insert(query, "messageLIKE" .. message) end
  table.insert(query, "ORDERBYDESCsys_created_on")
  return table.concat(query, "^"), opts
end

local function value(v)
  if type(v) == "table" then v = v.value or v.display_value end
  return (tostring(v or ""):gsub("\r\n?", "\n"))
end

local function show(message)
  if not message then return end
  view.open("log-message", { render = function(add) add(message) end })
  vim.wo.wrap = true
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
end

local function valid_rows(rows)
  if type(rows) ~= "table" then return false end
  if not next(rows) then return true end
  if not vim.islist(rows) then return false end
  for _, row in ipairs(rows) do
    if type(row) ~= "table" then return false end
  end
  return true
end

local latest

local function open(inst, query, opts)
  local call = { "query", "syslog", query, "--fields", "sys_created_on,level,source,message",
    "--limit", opts.limit, "--no-links", "--instance", inst, "--json" }
  local buf, rows, status

  local function refresh()
    latest = {}
    local request = latest
    rows, status = {}, "Reading syslog..."
    view.refresh("logs")
    util.snu(call, { cwd = require("nowsync.config").options.root }, function(ok, data, res)
      if latest ~= request or not vim.api.nvim_buf_is_valid(buf) then return end
      if not ok then
        local err = errors.describe(data, res)
        status = err.code == "E_ACL" and "No read access to syslog (ACL)." or "Reading syslog failed: " .. err.text
      elseif not data or not valid_rows(data.records) then
        status = "Unexpected syslog response from snu."
      else
        rows = data.records
        status = #rows == 0 and "No matching syslog entries." or nil
      end
      view.refresh("logs")
    end)
  end

  buf = view.open("logs", {
    render = function(add)
      add(("Syslog on %s (last %s)"):format(inst, opts.since), nil, "Title")
      view.hint(add, "<CR> full message  r refresh")
      if status then return add(status, nil, "Comment") end
      for _, row in ipairs(rows or {}) do
        local raw = value(row.level)
        local level = labels[tonumber(raw)] or raw:upper()
        local message = value(row.message)
        local line = ("%s  %-5s  %s  %s"):format(value(row.sys_created_on), level, value(row.source),
          message:match("^[^\n]*"))
        add(line:gsub("\n", " "), message, highlights[level])
      end
    end,
    keys = {
      ["<CR>"] = { show, "show full message" },
      r = { refresh, "refresh logs" },
    },
  })
  vim.b[buf].nowsync_instance = inst
  refresh()
end

function M.open(args)
  local query, opts = parse(args)
  if query then require("nowsync.instance").require(function(inst) open(inst, query, opts) end) end
end

return M
