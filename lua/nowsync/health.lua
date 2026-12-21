-- :checkhealth nowsync
local M = {}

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

  if vim.fn.executable("snu") == 1 then
    h.ok("snu on PATH: " .. vim.trim(vim.fn.system({ "snu", "--version" })))
  else
    h.warn("snu not on PATH; falling back to `npx -y @snutils/snu@latest` (slower).",
      { "npm install -g @snutils/snu" })
  end

  h.start("nowsync: bridge")
  h.info("Workspace: " .. cfg.root)
  local cmd = util.snu_cmd()
  vim.list_extend(cmd, { "status", "--json" })
  local res = vim.system(cmd, { text = true }):wait(20000)
  local ok, st = pcall(vim.json.decode, res.stdout or "")
  if ok and type(st) == "table" and st.running then
    h.ok(("Bridge running (%s, pid %s, http %s)"):format(st.hostKind, st.pid, st.httpPort))
    local cwd = require("nowsync.bridge").bridge_cwd(st.pid)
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

  cmd = util.snu_cmd()
  vim.list_extend(cmd, { "context", "--json" })
  res = vim.system(cmd, { text = true }):wait(20000)
  ok, st = pcall(vim.json.decode, res.stdout or "")
  if ok and type(st) == "table" and st.serviceNowReady then
    h.ok("Connected to ServiceNow: " .. ((st.auth and st.auth.origin) or "?"))
  else
    h.warn("ServiceNow not connected.", {
      "Install the SN Utils browser extension (https://snutils.com/install)",
      "SN Utils settings: enable 'sn-scriptsync buttons'",
      "On your instance type /token in the SN Utils slash box and keep the helper tab open",
    })
  end

  h.start("nowsync: completion")
  if vim.uv.fs_stat(cfg.root .. "/servicenow-globals.d.ts") then
    h.ok("ServiceNow types generated")
  else
    h.info("ServiceNow API types not installed.", { ":NowSync types" })
  end
end

return M
