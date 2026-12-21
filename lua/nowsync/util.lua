local M = {}

function M.notify(msg, level)
  vim.schedule(function()
    vim.notify(msg, level or vim.log.levels.INFO, { title = "nowsync" })
  end)
end

function M.is_windows()
  return vim.fn.has("win32") == 1
end

--- Command prefix for the SN Utils CLI.
function M.snu_cmd()
  local cfg = require("nowsync.config").options
  if cfg.snu_cmd then
    return type(cfg.snu_cmd) == "table" and vim.deepcopy(cfg.snu_cmd) or { cfg.snu_cmd }
  end
  if vim.fn.executable("snu") == 1 then
    return { "snu" }
  end
  local npx = M.is_windows() and "npx.cmd" or "npx"
  return { npx, "-y", "@snutils/snu@latest" }
end

--- Run snu with args. cb(ok, decoded_json_or_nil, result) is called on the main loop.
function M.snu(args, opts, cb)
  opts = opts or {}
  local cmd = M.snu_cmd()
  vim.list_extend(cmd, args)
  local ok_spawn, err = pcall(vim.system, cmd, { text = true, cwd = opts.cwd }, function(res)
    local out = res.code == 0 and res.stdout or res.stderr
    local okj, decoded = pcall(vim.json.decode, out or "")
    vim.schedule(function()
      cb(res.code == 0, okj and decoded or nil, res)
    end)
  end)
  if not ok_spawn then
    vim.schedule(function()
      cb(false, nil, { code = -1, stdout = "", stderr = tostring(err) })
    end)
  end
end

function M.read_json(path)
  local fd = io.open(path, "r")
  if not fd then return nil end
  local raw = fd:read("*a")
  fd:close()
  local ok, val = pcall(vim.json.decode, raw)
  return ok and val or nil
end

return M
