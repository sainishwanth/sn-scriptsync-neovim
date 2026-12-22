-- :NowSync queue - the Pending Saves view.
local util = require("nowsync.util")
local path = require("nowsync.path")
local queue = require("nowsync.queue")
local view = require("nowsync.view")

local M = {}

local HL = {
  failed = "DiagnosticError",
  unconfirmed = "DiagnosticWarn",
  held = "DiagnosticInfo",
  new = "DiagnosticInfo",
  syncing = "DiagnosticHint",
  approval = "DiagnosticHint",
}

local ticker

local function render(add)
  local list = queue.list()
  local delay = tonumber(require("nowsync.config").options.sync_delay) or 0
  local head = ("Pending Saves: %d"):format(#list)
  if queue.paused and delay > 0 then
    head = head .. "  auto-sync paused"
  elseif queue.deadline then
    head = head .. ("  auto-sync in %ds"):format(math.max(0, math.ceil((queue.deadline - vim.uv.now()) / 1000)))
  end
  add(head, nil, "Title")
  view.hint(add, "<CR> open  s sync  S sync all  d remove  D clear  c compare  p pause/resume")
  if #list == 0 then add("Nothing to sync.") end
  local group
  for _, e in ipairs(list) do
    local g = e.info.instance .. "/" .. e.info.scope
    if g ~= group then
      group = g
      add(g .. (path.is_safe_instance(e.info.instance) and "" or "   (asks before pushing)"), nil, "Directory")
    end
    add(("  %-11s %s%s"):format(e.state, path.label(e.info), e.reason and "   " .. e.reason:gsub("%s*\n%s*", " ") or ""),
      e, HL[e.state])
  end
end

local function stop_ticker()
  if ticker then
    ticker:stop()
    ticker:close()
    ticker = nil
  end
end

function M.open()
  local buf = view.open("queue", {
    render = render,
    event = "NowSyncQueue",
    keys = {
      ["<CR>"] = { function(e) if e then view.edit(e.file) end end, "open file" },
      s = { function(e) if e then queue.sync({ e.file }) end end, "sync this file" },
      S = { function() queue.sync_all() end, "sync everything, held files included" },
      d = { function(e) if e then queue.remove(e.file) end end, "remove from the queue (file is kept)" },
      D = { function() M.clear() end, "clear the queue" },
      c = { function(e) if e then require("nowsync.sync").diff(e.file) end end, "compare with the instance" },
      p = { function() M.pause() end, "pause / resume auto-sync" },
    },
  })
  stop_ticker()
  ticker = vim.uv.new_timer()
  ticker:start(1000, 1000, vim.schedule_wrap(function()
    if not vim.api.nvim_buf_is_valid(buf) then return stop_ticker() end
    if queue.deadline then view.refresh("queue") end
  end))
end

function M.clear()
  local n = #queue.list()
  if n == 0 then return end
  if vim.fn.confirm(("Remove %s from the queue? The files are kept."):format(util.plural(n, "file")), "&No\n&Yes", 1) == 2 then
    queue.clear()
  end
end

function M.pause()
  if (tonumber(require("nowsync.config").options.sync_delay) or 0) <= 0 then
    return util.notify("Auto-sync is off (sync_delay = 0); nothing to pause.")
  end
  if queue.paused then queue.resume() else queue.pause() end
end

return M
