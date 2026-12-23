-- Starts / inspects the standalone SN Utils bridge (`snu serve --detach`).
-- The bridge receives the ScriptSync icon pushes from the browser (WebSocket 1978) and writes
-- files relative to the folder it was started in, so it is always started in `root`.
local util = require("nowsync.util")

local M = {}

local function cfg() return require("nowsync.config").options end

--- Working directory of a running bridge (Linux only; nil elsewhere).
function M.bridge_cwd(pid)
  if not pid or vim.fn.has("linux") == 0 then return nil end
  return vim.uv.fs_readlink("/proc/" .. pid .. "/cwd")
end

function M.status(cb)
  util.snu({ "status", "--json" }, {}, function(ok, data)
    cb(ok and type(data) == "table" and data.running == true, type(data) == "table" and data or {})
  end)
end

function M.start(opts)
  opts = opts or {}
  vim.fn.mkdir(cfg().root, "p")
  M.status(function(running, st)
    if running then
      local cwd = M.bridge_cwd(st.pid)
      if cwd and vim.fs.normalize(cwd) ~= cfg().root then
        util.notify(("A bridge is already running from %s, not %s. Browser pushes land there. "
          .. "Run :NowSync restart to move it."):format(cwd, cfg().root), vim.log.levels.WARN)
      elseif not opts.quiet then
        util.notify("Bridge already running (" .. (st.hostKind or "?") .. ", pid " .. tostring(st.pid) .. ")")
      end
      return
    end
    util.snu({ "serve", "--detach" }, { cwd = cfg().root }, function(ok, _, res)
      if ok then
        if not opts.quiet then util.notify("Bridge started in " .. cfg().root) end
      else
        util.notify("Could not start the snu bridge: " .. (res.stderr or "") .. "\nRun :checkhealth nowsync",
          vim.log.levels.ERROR)
      end
    end)
  end)
end

function M.stop()
  util.snu({ "stop" }, {}, function(ok, _, res)
    util.notify(ok and "Bridge stopped" or ("Stop failed: " .. (res.stderr or "")),
      ok and vim.log.levels.INFO or vim.log.levels.ERROR)
  end)
end

function M.restart()
  local cmd = cfg().restart_cmd
  if cmd then
    local ok, err = pcall(vim.system, cmd, { text = true }, function(res)
      if res.code == 0 then
        util.notify("Bridge restarted. " .. require("nowsync.errors").connect)
      else
        util.error("Restart failed: " .. vim.trim(res.stderr or ""))
      end
    end)
    if not ok then util.error("Restart failed: " .. tostring(err)) end
    return
  end
  util.snu({ "stop" }, {}, function()
    vim.defer_fn(function() M.start() end, 500)
  end)
end

function M.toggle()
  M.status(function(running)
    if running then M.stop() else M.start() end
  end)
end

--- Connection details. This makes snu read once from the instance, so it only runs on request.
function M.context()
  local instance = require("nowsync.instance")
  local current = instance.current()
  local args = { "context", "--json" }
  if current then vim.list_extend(args, { "--instance", current }) end
  util.snu(args, {}, function(ok, ctx, res)
    if not ok or not ctx then
      return require("nowsync.errors").notify("Status", ctx, res)
    end
    instance.remember(ctx)
    local auth, helper = ctx.auth or {}, ctx.helper or {}
    local lines = {
      ctx.serviceNowReady and "Connected" or ("Not connected. " .. require("nowsync.errors").connect),
      "Instance: " .. (auth.instance or ctx.defaultInstance or "-") .. (auth.origin and " (" .. auth.origin .. ")" or ""),
      "Helper:   " .. (helper.tier or "-"),
    }
    local names = vim.tbl_map(function(i) return i.name end, ctx.instances or {})
    if #names > 0 then table.insert(lines, "Known:    " .. table.concat(names, ", ")) end
    for _, src in ipairs({ { "gates", "Bridge gate  " }, { "instanceGates", "Instance gate" } }) do
      local gates = ctx[src[1]] or {}
      local keys = vim.tbl_keys(gates)
      table.sort(keys)
      for _, k in ipairs(keys) do
        local v = gates[k]
        table.insert(lines, ("%s %s: %s"):format(src[2], k, type(v) == "table" and vim.inspect(v):gsub("%s+", " ") or tostring(v)))
      end
    end
    for _, w in ipairs(ctx.warnings or {}) do table.insert(lines, "Warning: " .. tostring(w)) end
    local inst = current or auth.instance or ctx.defaultInstance
    if not inst or not ctx.serviceNowReady then return util.notify(table.concat(lines, "\n")) end
    require("nowsync.current").refresh(inst, function(s)
      table.insert(lines, "Update set (" .. inst .. "): " .. (s.name or "unknown") .. (s.default and " (Default)" or ""))
      table.insert(lines, "State: " .. (s.state or "unknown"))
      table.insert(lines, "Application: " .. (s.app or s.scope or "unknown"))
      util.notify(table.concat(lines, "\n"))
    end, true)
  end)
end

return M
