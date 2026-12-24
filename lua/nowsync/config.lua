local M = {}

---@class NowSyncConfig
M.defaults = {
  -- Folder the bridge writes scripts into: <root>/<instance>/<scope>/<table>/<name>.<field>.<ext>
  root = vim.fn.expand("~/Documents/sn-scriptsync"),
  -- Command used to run the SN Utils CLI. nil = `snu` if on PATH, else `npx -y @snutils/snu@latest`
  -- (Linux and macOS; Windows needs snu installed).
  snu_cmd = nil,
  -- Start the snu bridge (in `root`) automatically when Neovim starts, if none is running.
  auto_start_bridge = true,
  -- Command for :NowSync restart when a service manager runs the bridge, e.g.
  --   { "systemctl", "--user", "restart", "snu-bridge" }
  restart_cmd = nil,
  -- true: :w pushes the file; :wa and other multi-file writes are queued (:NowSync queue).
  -- "always": every write pushes. false: every write is only queued.
  push_on_save = true,
  conflict_check = true,
  update_set_check = true,
  -- Ask before writing to an instance whose name does not end in one of these words (digits may follow:
  -- acmedev, acme-dev, acmedev2, dev12345). Entries with other characters are Lua patterns for the
  -- lower-case name, e.g. "^dev%-acme$". Set to false to never ask.
  safe_instance_patterns = { "dev", "uat", "test", "qa", "sbx", "sandbox", "stg", "staging", "pdi" },
  -- Queue files that change outside Neovim (agents, git, other editors).
  monitor_external = true,
  -- Seconds after which such changes are pushed automatically. 0 = only by hand. Instances that do not
  -- match safe_instance_patterns are never pushed automatically.
  sync_delay = 0,
  -- How long quitting may wait for a push that is still running (ms).
  exit_timeout = 15000,
  -- Open files in this Neovim when you click the ScriptSync icon in ServiceNow.
  open_on_push = true,
  -- Optional shell command run after a pushed file is opened, e.g. to raise the window:
  --   { "hyprctl", "dispatch", "focuswindow", "pid:" .. vim.fn.getpid() }
  focus_cmd = nil,
  -- Bridge log written by `snu serve --detach`; watched to detect browser pushes.
  log_file = vim.fn.expand("~/.sn-scriptsync/snu-bridge.log"),
  -- Disable autoformat (LazyVim / conform) and .editorconfig in synced buffers so saves don't rewrite
  -- whole scripts.
  disable_autoformat = true,
  lint = true, -- false to disable, or a table of rule codes to turn off
  -- Add a NowSync entry to the right-click menu of synced files.
  context_menu = true,
  -- Keep a marked block with workspace rules up to date in the agent files (AGENTS.md, CLAUDE.md, ...) that
  -- already exist in `root`. :NowSync agent install does it once.
  agent_instructions = false,
  -- Set to true to log snu commands and outcomes (never content) to stdpath("log")/nowsync.log.
  log_level = nil,
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  -- lists are replaced, not merged by index
  if opts and opts.safe_instance_patterns ~= nil then
    M.options.safe_instance_patterns = vim.deepcopy(opts.safe_instance_patterns)
  end
  M.options.root = vim.fs.normalize(vim.fn.expand(M.options.root))
  M.options.log_file = vim.fs.normalize(vim.fn.expand(M.options.log_file))
end

return M
