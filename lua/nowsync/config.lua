local M = {}

---@class NowSyncConfig
M.defaults = {
  -- Folder the bridge writes scripts into: <root>/<instance>/<scope>/<table>/<name>.<field>.<ext>
  root = vim.fn.expand("~/Documents/sn-scriptsync"),
  -- Command used to run the SN Utils CLI. nil = `snu` if on PATH, else `npx -y @snutils/snu@latest`.
  snu_cmd = nil,
  -- Start the snu bridge (in `root`) automatically when Neovim starts, if none is running.
  auto_start_bridge = true,
  -- Push a file to the instance on :w.
  push_on_save = true,
  -- Ask before pushing to an instance whose name does not match any of these Lua patterns.
  -- Set to false to never ask.
  safe_instance_patterns = { "dev", "uat", "test", "qa", "sbx", "sandbox", "stg", "staging", "pdi" },
  -- Open files in this Neovim when you click the ScriptSync icon in ServiceNow.
  open_on_push = true,
  -- Optional shell command run after a pushed file is opened, e.g. to raise the window:
  --   { "hyprctl", "dispatch", "focuswindow", "pid:" .. vim.fn.getpid() }
  focus_cmd = nil,
  -- Bridge log written by `snu serve --detach`; watched to detect browser pushes.
  log_file = vim.fn.expand("~/.sn-scriptsync/snu-bridge.log"),
  -- Disable autoformat (LazyVim / conform) in synced buffers so saves don't rewrite whole scripts.
  disable_autoformat = true,
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  M.options.root = vim.fs.normalize(vim.fn.expand(M.options.root))
  M.options.log_file = vim.fs.normalize(vim.fn.expand(M.options.log_file))
end

return M
