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
  util.snu({ "stop" }, {}, function()
    vim.defer_fn(function() M.start() end, 500)
  end)
end

function M.context()
  util.snu({ "context" }, {}, function(_, _, res)
    util.notify((res.stdout or "") .. (res.stderr or ""))
  end)
end

return M
