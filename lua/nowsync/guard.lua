-- The one place that decides whether a command may write to an instance.
-- Every write (push, queue sync, run, create, switch, sdk deploy) calls confirm() first.
-- Timers never call it: they skip instances that would need a prompt.
local M = {}

--- @param instance string|nil target instance; without one nothing may be written
--- @param action string e.g. "Push 3 files"
--- @param opts table|nil { always = ask even on dev/test, detail = extra text }
function M.confirm(instance, action, opts)
  opts = opts or {}
  if not instance or instance == "" then
    require("nowsync.util").error("No target instance; nothing was sent.")
    return false
  end
  local safe = require("nowsync.path").is_safe_instance(instance)
  if safe and not opts.always then return true end
  local msg = ("%s to '%s'?"):format(action, instance)
  if opts.on then msg = ("%s on '%s'?"):format(action, instance) end
  if not safe then msg = msg .. "\nThis does not look like a dev/test instance." end
  if opts.detail then msg = msg .. "\n" .. opts.detail end
  if opts.accept then
    require("nowsync.prompt").select({ "No", "Yes" }, { prompt = msg }, function(choice)
      if choice == "Yes" then opts.accept() end
    end)
    return false
  end
  return vim.fn.confirm(msg, "&No\n&Yes", 1, safe and "Question" or "Warning") == 2
end

return M
