-- Opens files sent from the browser. The snu bridge logs
--   [snu] Saved <relative path> (pushed from <instance>)
-- for every ScriptSync icon click; we poll the log and open the file.
-- With several Neovim instances, only the most recently focused one opens it.
local util = require("nowsync.util")

local M = {}

local poll, offset
local claim_file = vim.fs.joinpath(vim.fn.stdpath("state"), "nowsync-active-pid")

local function cfg() return require("nowsync.config").options end

local function claim()
  local fd = io.open(claim_file, "w")
  if fd then
    fd:write(tostring(vim.uv.os_getpid()))
    fd:close()
  end
end

local function pid_alive(pid)
  if not pid then return false end
  local ok = pcall(vim.uv.kill, pid, 0)
  return ok
end

local function is_active()
  local fd = io.open(claim_file, "r")
  if not fd then return true end
  local pid = tonumber(fd:read("*l") or "")
  fd:close()
  if pid == vim.uv.os_getpid() then return true end
  if not pid_alive(pid) then
    claim()
    return true
  end
  return false
end

local function open(rel)
  local file = cfg().root .. "/" .. rel
  if vim.fn.filereadable(file) == 0 then return end
  local bufnr = vim.fn.bufnr(file)
  if bufnr ~= -1 and vim.bo[bufnr].modified then
    util.notify(rel .. " was sent from the browser but you have unsaved changes in it; not reloaded.",
      vim.log.levels.WARN)
    return
  end
  vim.cmd.edit(vim.fn.fnameescape(file))
  vim.cmd("checktime")
  if cfg().focus_cmd then pcall(vim.system, cfg().focus_cmd) end
end

local function read_new()
  local f = cfg().log_file
  local st = vim.uv.fs_stat(f)
  if not st then return end
  if offset == nil or st.size < offset then offset = st.size return end -- first run / log rotated
  if st.size == offset then return end
  local fd = vim.uv.fs_open(f, "r", 438)
  if not fd then return end
  local data = vim.uv.fs_read(fd, st.size - offset, offset) or ""
  vim.uv.fs_close(fd)
  offset = st.size
  if not is_active() then return end
  for line in data:gmatch("[^\r\n]+") do
    local rel = line:match("%[snu%] Saved (.-) %(pushed from ")
    if rel then
      vim.schedule(function() open(rel) end)
    end
  end
end

function M.start()
  if poll then return end
  claim()
  vim.api.nvim_create_autocmd("FocusGained", {
    group = vim.api.nvim_create_augroup("nowsync-watch", { clear = true }),
    callback = claim,
  })
  local st = vim.uv.fs_stat(cfg().log_file)
  offset = st and st.size or 0
  poll = vim.uv.new_timer()
  poll:start(500, 500, function()
    local ok = pcall(read_new)
    if not ok then offset = nil end
  end)
end

function M.stop()
  if poll then
    poll:stop()
    poll:close()
    poll = nil
  end
end

return M
