-- Follows the snu bridge log. For every ScriptSync icon click the bridge writes the file and logs
--   [snu] Saved <relative path> (pushed from <instance>)
-- We poll the log, remember the content as the instance version and (open_on_push) open the file.
-- With several Neovim instances, only the most recently focused one opens it.
local util = require("nowsync.util")

local M = {}

local poll, offset
local partial = ""
local claim_file = vim.fs.joinpath(vim.fn.stdpath("state"), "nowsync-active-pid")

local function cfg() return require("nowsync.config").options end

function M.claim()
  local fd = io.open(claim_file, "w")
  if fd then
    fd:write(tostring(vim.uv.os_getpid()))
    fd:close()
  end
end

local function pid_alive(pid)
  if not pid then return false end
  local ok, ret = pcall(vim.uv.kill, pid, 0)
  return ok and ret == 0
end

--- True in the Neovim that was focused last. Only that one opens clicks and queues outside changes.
function M.is_active()
  local fd = io.open(claim_file, "r")
  if not fd then return true end
  local pid = tonumber(fd:read("*l") or "")
  fd:close()
  if pid == vim.uv.os_getpid() then return true end
  if not pid_alive(pid) then
    M.claim()
    return true
  end
  return false
end

local function open(rel, file)
  if util.is_modified(file) then
    util.warn(rel .. " was sent from the browser but you have unsaved changes in it; not reloaded.")
    return
  end
  util.edit(file)
  vim.cmd("checktime")
  if cfg().focus_cmd then pcall(vim.system, cfg().focus_cmd) end
end

--- The bridge has already overwritten the file; keep a copy of changes that were never pushed.
local function rescue(rel, entry, file)
  if not entry.content or entry.content == util.read_file(file) then return end
  local copy = vim.fs.joinpath(vim.fn.stdpath("state"), "nowsync", "backup",
    os.date("%Y%m%d-%H%M%S-") .. rel:gsub("/", "__"))
  local base, n = copy, 1
  while vim.uv.fs_stat(copy) do -- two clicks within a second
    n = n + 1
    copy = base .. "." .. n
  end
  if util.write_file(copy, entry.content) then
    util.warn(rel .. " was replaced from the browser. Your unpushed version is in " .. copy)
  else
    util.error(rel .. " was replaced from the browser and your unpushed version could not be saved to " .. copy)
  end
end

local function received(rel)
  rel = rel:gsub("\\", "/")
  local file = util.in_root(rel)
  if not file or vim.fn.filereadable(file) == 0 then return end
  local queue = require("nowsync.queue")
  local entry = queue.get(file)
  if entry then rescue(rel, entry, file) end
  require("nowsync.known").synced(file)
  if entry and entry.state ~= "syncing" and entry.state ~= "approval" then queue.remove(file) end
  local info = require("nowsync.path").parse(file)
  if info then require("nowsync.reconnect").offer(info.instance) end
  if cfg().open_on_push and M.is_active() then open(rel, file) end
end

--- Handle everything the bridge has logged since the last call.
function M.drain()
  local f = cfg().log_file
  local st = vim.uv.fs_stat(f)
  if not st then
    offset, partial = 0, "" -- created later: read it from the start
    return
  end
  if offset == nil then offset = st.size end
  if st.size < offset then offset, partial = 0, "" end -- truncated by a bridge restart
  if st.size == offset then return end
  local fd = vim.uv.fs_open(f, "r", 438)
  if not fd then return end
  local data = vim.uv.fs_read(fd, st.size - offset, offset) or ""
  vim.uv.fs_close(fd)
  offset = offset + #data
  data = partial .. data
  local complete = data:match("^.*\n") or ""
  partial = data:sub(#complete + 1)
  for line in complete:gmatch("[^\r\n]+") do
    local rel = line:match("%[snu%] Saved (.-) %(pushed from ")
    if rel then received(rel) end
  end
end

--- A helper may start Neovim for a click that is already in the log. If that click is the last thing logged and
--- the file was not touched since, the file is what the instance had.
local function launched_by_click(st)
  local fd = st and vim.uv.fs_open(cfg().log_file, "r", 438)
  if not fd then return end
  local tail = vim.uv.fs_read(fd, 4096, math.max(0, st.size - 4096)) or ""
  vim.uv.fs_close(fd)
  local rel = vim.trim(tail):match("[^\r\n]*$"):match("%[snu%] Saved (.-) %(pushed from ")
  local file = rel and util.in_root(rel)
  local fst = file and vim.uv.fs_stat(file)
  if fst and math.abs(st.mtime.sec - fst.mtime.sec) <= 2 then require("nowsync.known").synced(file) end
end

function M.start()
  if poll then return end
  M.claim()
  vim.api.nvim_create_autocmd({ "FocusGained", "VimResume" }, {
    group = vim.api.nvim_create_augroup("nowsync-watch", { clear = true }),
    callback = M.claim,
  })
  local st = vim.uv.fs_stat(cfg().log_file)
  offset, partial = st and st.size or 0, ""
  launched_by_click(st)
  poll = vim.uv.new_timer()
  poll:start(500, 500, vim.schedule_wrap(function()
    if not poll then return end
    local ok, err = pcall(M.drain)
    if not ok then util.log("log watcher: " .. tostring(err)) end
  end))
end

function M.stop()
  if poll then
    poll:stop()
    poll:close()
    poll = nil
  end
end

return M
