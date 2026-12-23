-- Decides what a buffer write means.
-- One write of the current buffer in one event-loop turn is an explicit save and is pushed. :wa, :wqa and
-- writes of several buffers at once (rename refactorings, some auto-save plugins) are only queued as held.
-- Neovim gives no way to tell a single auto-save from :w; use push_on_save = false if you run one.
local util = require("nowsync.util")
local path = require("nowsync.path")

local M = {}

local batch = {}
local skip = {}
local save_all, closing = false, false
local told_sdk = {}

local function cfg() return require("nowsync.config").options end

--- The next write of this file is pushed by the caller.
function M.skip(file) skip[vim.fs.normalize(file)] = true end

--- Typed command line, seen just before it runs.
function M.on_cmdline(line)
  local cmd = line:gsub("^[%s:]*sil%a*!?%s+", ""):match("^[%s:]*(%a+)") or ""
  save_all = false
  closing = cmd == "wq" or cmd == "x" or cmd == "xit" or cmd == "exit"
  vim.schedule(function() save_all, closing = false, false end) -- runs after the command itself
  for _, full in ipairs({ "wall", "wqall", "xall", "bufdo", "argdo", "windo", "tabdo", "cdo", "cfdo", "ldo", "lfdo" }) do
    local short = ({ wall = 2, wqall = 3, xall = 2 })[full] or #full
    if #cmd >= short and full:sub(1, #cmd) == cmd then save_all = true end
  end
end

--- file = the path that was written; with `:w other/path` that is not the buffer's own file.
function M.on_write(buf, file)
  file = vim.fs.normalize(vim.fn.fnamemodify(file, ":p"))
  local info = path.parse(file)
  if not info then
    local project = path.sdk_project(file)
    if project and not told_sdk[project] then
      told_sdk[project] = true
      util.notify("NOW SDK app: files are not synced on save. Use :NowSync sdk deploy.")
    end
    return
  end
  require("nowsync.known").mark(file)
  if skip[file] then
    skip[file] = nil
    return
  end
  for _, w in ipairs(batch) do
    if w.file == file then return end
  end
  table.insert(batch, { file = file, closing = closing, single = buf == vim.api.nvim_get_current_buf() and not save_all })
  if #batch == 1 then vim.schedule(M.settle) end
end

--- Act on the writes collected in this turn.
function M.settle(quitting)
  local writes = batch
  batch, save_all = {}, false
  if #writes == 0 then return end
  local files = vim.tbl_map(function(w) return w.file end, writes)
  local queue = require("nowsync.queue")
  local mode = cfg().push_on_save
  if mode == "always" or (mode and #writes == 1 and writes[1].single) then
    return queue.sync(files, { quitting = writes[1].closing })
  end

  if mode and quitting and #vim.api.nvim_list_uis() > 0 then
    if vim.fn.confirm(("Push %s before quitting?"):format(util.plural(#files, "saved file")), "&No\n&Yes", 1) == 2 then
      return queue.sync(files)
    end
  end
  for _, f in ipairs(files) do
    queue.add(f, { held = true, reason = mode and "saved together with other files" or "push on save is off" })
  end
  if mode then
    util.notify(("%s saved locally, not pushed. :NowSync queue to review, :NowSync sync to push."):format(
      util.plural(#files, "file")))
  end
end

--- :wq pushes too: finish what was started, then keep the rest for the next session.
function M.on_exit()
  local queue = require("nowsync.queue")
  queue.exiting = true
  M.settle(true)
  if queue.busy() then vim.wait(cfg().exit_timeout, function() return not queue.busy() end, 20) end
  queue.persist()
end

function M.teardown() batch, skip, save_all, closing, told_sdk = {}, {}, false, false, {} end

return M
