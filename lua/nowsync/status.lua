-- Cached connection state for statuslines. Learned from the outcome of commands that run anyway and,
-- at most once a minute while a statusline asks for it, from `snu status` (local, no instance call).
local M = {}

local state = { bridge = nil, connected = nil, instance = nil, checked = 0 }

local LOCAL = { status = true, stop = true, serve = true, restart = true, review = true, negotiate = true }

--- Called for every finished snu command.
function M.observe(args, ok, data, background)
  local code = type(data) == "table" and data.code or nil
  if args[1] == "status" then
    state.bridge = ok and type(data) == "table" and data.running == true
    if not state.bridge then state.connected = nil end
  elseif args[1] == "context" then
    if ok and type(data) == "table" then
      state.bridge = data.bridgeReady ~= false
      state.connected = data.serviceNowReady == true
      local inst = type(data.auth) == "table" and data.auth.instance or data.defaultInstance
      state.instance = inst or state.instance
      if state.connected and inst then require("nowsync.reconnect").offer(inst) end
    end
  elseif args[1] == "stop" then
    if ok then state.bridge, state.connected = false, nil end
  elseif not LOCAL[args[1]] then
    if ok then
      state.bridge, state.connected = true, true
      for i, a in ipairs(args) do
        if a == "--instance" then
          state.instance = args[i + 1]
          if not background and (not data or data.success ~= false) then
            require("nowsync.reconnect").offer(state.instance)
          end
        end
      end
    elseif code == "E_BROWSER_DISCONNECTED" then
      state.bridge, state.connected = true, false
    end
  end
  M.redraw()
end

function M.redraw()
  vim.schedule(function() pcall(vim.cmd.redrawstatus, { bang = true }) end)
end

--- Statusline text, e.g. "sn: irmdev 2 pending". Cheap; safe to call on every redraw.
function M.get()
  if vim.uv.now() - state.checked > 60000 then
    state.checked = vim.uv.now()
    vim.schedule(function() require("nowsync.bridge").status(function() end) end)
  end
  local q = require("nowsync.queue").counts()
  local parts = {}
  local info = require("nowsync.path").parse(vim.api.nvim_buf_get_name(0))
  if state.bridge == false then
    table.insert(parts, "stopped")
  elseif state.connected == false then
    table.insert(parts, "no helper")
  elseif state.connected and not info then
    table.insert(parts, state.instance or "connected")
  end
  if info then
    table.insert(parts, info.instance)
    local label = require("nowsync.current").label(info.instance)
    if label then table.insert(parts, label) end
  end
  if q.failed + q.unconfirmed > 0 then table.insert(parts, (q.failed + q.unconfirmed) .. " failed") end
  if q.syncing > 0 then table.insert(parts, "syncing " .. q.syncing) end
  if q.waiting > 0 then table.insert(parts, q.waiting .. " pending") end
  return #parts > 0 and "sn: " .. table.concat(parts, " ") or "sn"
end

function M.state() return state end

return M
