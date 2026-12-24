-- :checkhealth nowsync
local M = {}

local function sdk(h, bridge_cwd, ctx)
  local all = {}
  local s = require("nowsync.sdk")
  -- only look when there is a project nearby; no prompts from a health check
  local hit = vim.fs.find("now.config.json", { upward = true, path = vim.fn.getcwd() })[1]
  if hit then table.insert(all, vim.fs.dirname(hit)) end
  if #all == 0 then return end
  h.start("nowsync: NOW SDK app")
  local p = s.describe(vim.fs.normalize(all[1]))
  h.info(("%s (%s) in %s"):format(p.name, p.scope, p.dir))
  if p.problem then h.error(p.problem) else h.ok("NOW SDK " .. p.sdk) end
  local real = vim.uv.fs_realpath(p.dir) or p.dir
  if bridge_cwd and not vim.startswith(real .. "/", vim.fs.normalize(bridge_cwd) .. "/") then
    h.error("The project is outside the bridge folder " .. bridge_cwd, { "Move or clone it there; a symlink does not work" })
  end
  if not vim.fs.find(".git", { upward = true, path = p.dir })[1] then
    h.warn("The project is not in git; a pull that changes files will ask first")
  end
  local caps = ctx and ctx.helper and ctx.helper.capabilities or {}
  if ctx and ctx.serviceNowReady and not (caps.sdkDeploy and caps.sdkPull) then
    h.warn("The connected SN Utils helper does not report SDK deploy/pull support", { "Update the SN Utils extension" })
  end
end

function M.check()
  local h = vim.health
  local cfg = require("nowsync.config").options
  local util = require("nowsync.util")

  h.start("nowsync: requirements")
  if vim.fn.has("nvim-0.10") == 1 then
    h.ok("Neovim " .. tostring(vim.version()))
  else
    h.error("Neovim 0.10+ required (uses vim.system, vim.uv, vim.ui.open)")
  end

  local node = util.is_windows() and "node.exe" or "node"
  if vim.fn.executable(node) == 1 then
    local v = vim.trim(vim.fn.system({ node, "--version" }))
    local major = tonumber(v:match("^v(%d+)") or "0")
    if major >= 20 then h.ok("Node.js " .. v) else h.error("Node.js " .. v .. " found; snu needs 20+") end
  else
    h.error("Node.js not found. snu (the SN Utils CLI) needs Node.js 20+.")
  end

  local prefix, err = util.snu_cmd()
  if not prefix then return h.error(err) end
  if cfg.snu_cmd then
    h.ok("snu command: " .. table.concat(prefix, " "))
  elseif vim.fn.executable("snu") == 1 then
    h.ok("snu on PATH: " .. vim.trim(vim.fn.system(vim.list_extend(vim.list_slice(prefix), { "--version" }))))
  else
    h.warn("snu not on PATH; falling back to `npx -y @snutils/snu@latest` (slower).",
      { "npm install -g @snutils/snu" })
  end

  local function snu(...)
    local cmd = vim.list_slice(prefix)
    vim.list_extend(cmd, { ... })
    local ok, proc = pcall(vim.system, cmd, { text = true })
    return ok and util.decode(proc:wait(20000).stdout) or nil
  end

  h.start("nowsync: bridge")
  h.info("Workspace: " .. cfg.root)
  local cwd
  local st = snu("status", "--json")
  if st and st.running then
    h.ok(("Bridge running (%s, pid %s, http %s)"):format(st.hostKind, st.pid, st.httpPort))
    cwd = require("nowsync.bridge").bridge_cwd(st.pid)
    if cwd and vim.fs.normalize(cwd) ~= cfg.root then
      h.warn("Bridge runs from " .. cwd .. "; browser pushes are written there, not to " .. cfg.root,
        { ":NowSync restart" })
    end
    if st.hostKind ~= "standalone" then
      h.info("Bridge is hosted by an editor (VS Code). Pushes from the browser go to VS Code, not Neovim.")
    end
  else
    h.warn("No bridge running.", { ":NowSync start" })
  end

  local ctx = snu("context", "--json")
  if ctx and ctx.serviceNowReady then
    h.ok("Connected to ServiceNow: " .. ((ctx.auth and ctx.auth.origin) or "?"))
  else
    h.warn("ServiceNow not connected.", {
      "Install the SN Utils browser extension (https://snutils.com/install)",
      "SN Utils settings: enable 'sn-scriptsync buttons'",
      require("nowsync.errors").connect,
    })
  end

  h.start("nowsync: safety")
  if cfg.safe_instance_patterns == false then
    h.warn("safe_instance_patterns is false: no instance asks for confirmation, and sync_delay applies to all of them")
  else
    h.ok("Asks before writing to instances that do not match: " .. table.concat(cfg.safe_instance_patterns, ", "))
  end
  for _, name in ipairs(require("nowsync.instance").list()) do
    h.info(name .. ": " .. (require("nowsync.path").is_safe_instance(name) and "dev/test, no prompt" or "asks before writing"))
  end
  h.info(cfg.sync_delay > 0 and ("Outside changes are pushed after " .. cfg.sync_delay .. " s (dev/test only)")
    or "Outside changes wait in :NowSync queue")

  sdk(h, cwd, ctx)

  h.start("nowsync: completion")
  if vim.uv.fs_stat(cfg.root .. "/servicenow-globals.d.ts") then
    h.ok("ServiceNow types generated")
  else
    h.info("ServiceNow API types not installed. Run :NowSync types")
  end
end

return M
