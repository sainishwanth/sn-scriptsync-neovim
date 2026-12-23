-- A picker may stay open while other reads finish.
local M = {}
local pending, active = {}, false

local function next_prompt()
  if active or #pending == 0 then return end
  active = true
  vim.schedule(function()
    local show = table.remove(pending, 1)
    local function done()
      active = false
      next_prompt()
    end
    if require("nowsync.queue").exiting then return done() end
    local ok, err = pcall(show, done)
    if not ok then -- a broken picker must not block every later question
      require("nowsync.util").error("Question could not be shown: " .. tostring(err))
      if active then done() end
    end
  end)
end

function M.select(items, opts, cb, valid)
  table.insert(pending, function(done)
    if valid and not valid() then return done() end
    vim.ui.select(items, opts, function(choice)
      done()
      if not require("nowsync.queue").exiting and (not valid or valid()) then cb(choice) end
    end)
  end)
  next_prompt()
end

return M
