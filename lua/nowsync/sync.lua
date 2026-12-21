local util = require("nowsync.util")
local path = require("nowsync.path")

local M = {}

local function cfg() return require("nowsync.config").options end

function M.push(file, opts)
  opts = opts or {}
  local info = path.parse(file)
  if not info then
    util.notify("Not a synced ServiceNow file: " .. file, vim.log.levels.WARN)
    return
  end
  if info.field:match("^variable%-") then
    util.notify("Flow variable fields can't be pushed from Neovim; edit them in the browser.", vim.log.levels.WARN)
    return
  end
  local sys_id = path.sys_id(info)
  if not sys_id then
    util.notify("No sys_id for '" .. info.name .. "' in " .. info.map .. ". Pull or send it from the browser first.",
      vim.log.levels.ERROR)
    return
  end
  local label = info.table .. "/" .. info.name .. "." .. info.field
  if not opts.force and not path.is_safe_instance(info.instance) then
    local ans = vim.fn.confirm(
      "Push " .. label .. " to '" .. info.instance .. "'?\nThis does not look like a dev/test instance.",
      "&No\n&Yes", 1)
    if ans ~= 2 then
      util.notify("Not pushed (saved locally only).", vim.log.levels.WARN)
      return
    end
  end
  util.snu({ "record", "update", info.table, sys_id, info.field, "--file", file,
             "--instance", info.instance, "--json" }, { cwd = cfg().root },
    function(ok, data, res)
      if ok then
        util.notify("Pushed " .. label .. " -> " .. info.instance)
        return
      end
      local code = type(data) == "table" and data.code or nil
      local msg = type(data) == "table" and data.error or (res.stderr ~= "" and res.stderr or res.stdout)
      if code == "E_REVIEW_PENDING" then
        local rid = data.details and data.details.reviewId or "?"
        util.notify("Push of " .. label .. " is waiting for approval in the SN Utils helper tab (review " .. rid .. ").",
          vim.log.levels.WARN)
      elseif code == "E_BROWSER_DISCONNECTED" then
        util.notify("ServiceNow is not connected. In the instance, type /token in the SN Utils slash box, keep the "
          .. "helper tab open, then :NowSync push", vim.log.levels.ERROR)
      else
        util.notify("Push failed" .. (code and (" (" .. code .. ")") or "") .. ": " .. tostring(msg), vim.log.levels.ERROR)
      end
    end)
end

function M.pull(tbl, query)
  local args = { "pull", tbl }
  if query and query ~= "" then table.insert(args, query) end
  table.insert(args, "--json")
  util.snu(args, { cwd = cfg().root }, function(ok, data, res)
    if not ok then
      util.notify("Pull failed: " .. (type(data) == "table" and tostring(data.error) or res.stderr), vim.log.levels.ERROR)
      return
    end
    local recs = type(data) == "table" and (data.records or (data.result and data.result.records)) or {}
    local files = {}
    for _, r in ipairs(recs or {}) do
      for _, f in ipairs(r.files or {}) do
        if f.action ~= "skipped_empty" then table.insert(files, cfg().root .. "/" .. f.path) end
      end
    end
    for _, f in ipairs(files) do vim.cmd.edit(vim.fn.fnameescape(f)) end
    util.notify(("Pulled %d file(s) from %d record(s)"):format(#files, #recs))
  end)
end

--- Reload the current file's field from the instance (overwrites local content).
function M.refresh(file)
  local info = path.parse(file)
  local sys_id = info and path.sys_id(info)
  if not sys_id then
    util.notify("Not a synced file (or no sys_id in _map.json).", vim.log.levels.WARN)
    return
  end
  util.snu({ "pull", info.table, "sys_id=" .. sys_id, "--instance", info.instance, "--json" }, { cwd = cfg().root },
    function(ok, data, res)
      if not ok then
        util.notify("Refresh failed: " .. (type(data) == "table" and tostring(data.error) or res.stderr), vim.log.levels.ERROR)
        return
      end
      vim.cmd("checktime")
      util.notify("Refreshed " .. info.name .. " from " .. info.instance)
    end)
end

--- Open the current record in the browser.
function M.open_in_browser(file)
  local info = path.parse(file)
  local sys_id = info and path.sys_id(info)
  if not sys_id then
    util.notify("Not a synced file (or no sys_id in _map.json).", vim.log.levels.WARN)
    return
  end
  local url = ("https://%s.service-now.com/%s.do?sys_id=%s"):format(info.instance, info.table, sys_id)
  vim.ui.open(url)
end

return M
