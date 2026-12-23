local M = {}

function M.offer(inst)
  local q = require("nowsync.queue")
  if q.exiting then return end
  local held = {}
  for _, e in ipairs(q.list()) do
    if e.info.instance == inst and e.state == "held" and e.disconnected and not e.offered then
      e.offered = true
      held[e.file] = e.disconnected
    end
  end
  if not next(held) then return end

  local function files()
    local out = {}
    for file, token in pairs(held) do
      local e = q.get(file)
      if e and e.state == "held" and e.disconnected == token then table.insert(out, file) end
    end
    return out
  end
  local n = vim.tbl_count(held)
  local msg = (n == 1 and "1 file was" or n .. " files were") .. " not sent while disconnected: " .. inst
  require("nowsync.prompt").select({ "Send now", "Show queue", "Later" }, { prompt = msg }, function(choice)
    if choice == "Send now" then
      q.sync(files(), { async = true })
    elseif choice == "Show queue" then
      require("nowsync.queue_view").open()
    end
  end, function() return #files() > 0 end)
end

return M
