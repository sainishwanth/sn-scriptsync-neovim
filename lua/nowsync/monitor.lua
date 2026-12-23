-- Notices files changed outside this Neovim (agents, git, other editors) and puts them in the queue.
-- Recursive fs events do not exist on Linux, so every folder of the workspace layout gets its own
-- watcher. Changes are compared by content, so files written by snu or saved here are ignored.
local util = require("nowsync.util")
local path = require("nowsync.path")
local known = require("nowsync.known")

local M = {}

local watchers = {} -- dir -> uv_fs_event
local touched = {} -- file or dir -> true
local debounce
local holds = 0
local running = false
local warned = false
local distrust = {} -- path prefix -> time until which changes may still come from snu

local function cfg() return require("nowsync.config").options end

--- Depth below root: 1 instance, 2 scope, 3 table, 4 widget folder, 5 its sp_ng_template folder.
local function wanted(dir)
  local root = cfg().root
  if dir == root then return true end
  if not vim.startswith(dir, root .. "/") then return false end
  local segs = vim.split(dir:sub(#root + 2), "/")
  for _, s in ipairs(segs) do
    if s:match("^[._]") then return false end
  end
  if path.NOT_INSTANCES[segs[1]] or segs[2] == "agent" or path.NOT_TABLES[segs[3] or ""] then return false end
  if vim.uv.fs_stat(dir .. "/now.config.json") then return false end
  return #segs <= 3 or (path.FOLDER_TABLES[segs[3]] and (#segs == 4 or (#segs == 5 and segs[5] == "sp_ng_template")))
end

local function unwatch(dir)
  local w = watchers[dir]
  watchers[dir] = nil
  if w and not w:is_closing() then w:close() end
end

local function poke()
  if not debounce then return end
  debounce:stop()
  debounce:start(200, 0, vim.schedule_wrap(function() M.process() end))
end

local pending_dirs = {}

--- Watch one folder and take its present files as the baseline. Returns its subfolders.
local function watch(dir)
  if watchers[dir] or not wanted(dir) then return {} end
  local w = vim.uv.new_fs_event()
  local ok = w and w:start(dir, {}, function(err, name)
    if err then return end
    touched[name and (dir .. "/" .. name) or dir] = true
    poke()
  end)
  if not ok then
    if w then w:close() end
    if not warned and vim.uv.fs_stat(dir) then
      warned = true
      util.warn("Can't watch every workspace folder (system limit?); outside changes may be missed.")
    end
    return {}
  end
  watchers[dir] = w
  local subs = {}
  for name, kind in vim.fs.dir(dir) do
    local p = dir .. "/" .. name
    if kind == "directory" then
      table.insert(subs, p)
    elseif kind == "file" and known.get(p) == nil and path.parse(p) then
      known.mark(p)
    end
  end
  return subs
end

--- Work through folders in slices so a large workspace does not block startup.
local function crawl()
  if not running then return end
  for _ = 1, 25 do
    local dir = table.remove(pending_dirs)
    if not dir then return end
    vim.list_extend(pending_dirs, watch(dir))
  end
  vim.defer_fn(crawl, 5)
end

local function add_dir(dir)
  table.insert(pending_dirs, dir)
  crawl()
end

--- While snu writes files on our behalf, changes are collected but not judged.
function M.hold() holds = holds + 1 end

function M.release()
  holds = math.max(0, holds - 1)
  if running and not watchers[cfg().root] and vim.uv.fs_stat(cfg().root) then add_dir(cfg().root) end
  if holds == 0 and next(touched) then poke() end
end

--- snu may still be writing below `prefix` although the command returned (timeout).
function M.expect_writes(prefix, ms) distrust[prefix] = vim.uv.now() + ms end

local function maybe_snu(file)
  for prefix, till in pairs(distrust) do
    if vim.uv.now() > till then
      distrust[prefix] = nil
    elseif vim.startswith(file, prefix) then
      return true
    end
  end
  return false
end

function M.process()
  if holds > 0 or not running then return end
  local paths = touched
  touched = {}
  if not next(paths) then return end
  local watcher, queue = require("nowsync.watch"), require("nowsync.queue")
  watcher.drain() -- browser clicks are the instance's own content
  local added, reload, active = {}, false, watcher.is_active()
  for p in pairs(paths) do
    local st = vim.uv.fs_stat(p)
    if not st then
      if watchers[p] then unwatch(p) end
    elseif st.type == "directory" then
      add_dir(p)
    elseif vim.fs.basename(p) == "_map.json" then
      queue.recheck_new()
    else
      local info = path.parse(p)
      local before = info and known.get(p)
      local data = info and util.read_file(p)
      if data and util.hash(data) ~= before then
        known.mark(p, util.hash(data))
        reload = true
        -- A file that appears with a known sys_id was pulled or checked out, not edited.
        local created = before == nil and path.sys_id(info) ~= nil
        if active and not created then
          queue.add(p, maybe_snu(p) and { held = true, reason = "may come from the scope load that timed out" }
            or { reason = "changed outside Neovim" })
          table.insert(added, p)
        end
      end
    end
  end
  if reload then pcall(vim.cmd.checktime) end
  if #added > 0 then
    util.notify(("%s changed outside Neovim: %s. :NowSync queue"):format(util.plural(#added, "file"),
      table.concat(vim.tbl_map(vim.fs.basename, vim.list_slice(added, 1, 3)), ", ") .. (#added > 3 and ", ..." or "")))
  end
end

function M.start()
  if running then return end
  running = true
  debounce = vim.uv.new_timer()
  require("nowsync.watch").start()
  pcall(vim.fn.mkdir, cfg().root, "p") -- on first use there is no workspace to watch yet
  if vim.uv.fs_stat(cfg().root) then add_dir(cfg().root) end
end

function M.stop()
  running = false
  for dir in pairs(watchers) do unwatch(dir) end
  pending_dirs, touched, holds = {}, {}, 0
  if debounce then
    debounce:stop()
    debounce:close()
    debounce = nil
  end
end

--- For :NowSync info and tests.
function M.watching() return vim.tbl_count(watchers) end

return M
