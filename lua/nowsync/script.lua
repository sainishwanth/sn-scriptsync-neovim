-- Background scripts. Files live in <instance>/<scope>/background/ and are never pushed as records.
-- `snu run` always runs in the global scope, so files of other scopes are refused.
local util = require("nowsync.util")
local path = require("nowsync.path")
local errors = require("nowsync.errors")
local guard = require("nowsync.guard")
local view = require("nowsync.view")

local M = {}

local job -- the running script

local function range_text(opts)
  if not opts or not opts.range or opts.range == 0 then return nil end
  return table.concat(vim.api.nvim_buf_get_lines(0, opts.line1 - 1, opts.line2, false), "\n")
end

--- Copy the selected lines (or nothing) into a new background file and open it.
--- in_scope = use the current file's scope folder instead of global.
function M.new(opts, in_scope, on_open)
  local text = range_text(opts)
  local ctx = path.context(vim.api.nvim_buf_get_name(0))
  require("nowsync.instance").require(function(inst)
    local scope = in_scope and ctx.scope or "global"
    local dir = table.concat({ require("nowsync.config").options.root, inst, scope, "background" }, "/")
    local _, usec = vim.uv.gettimeofday()
    local file = ("%s/script-%s-%03d.bg.js"):format(dir, os.date("%Y%m%d-%H%M%S"), math.floor(usec / 1000))
    util.write_file(file, ("gs.info('Background script, scope: ' + gs.getCurrentScopeName());\n%s"):format(text or ""))
    util.edit(file)
    if on_open then
      on_open()
    elseif scope ~= "global" then
      util.warn("snu can only run scripts in global; :NowSync run will refuse this file. Run it in the browser.")
    end
  end)
end

local function render(add)
  if not job then return add("No script has been run.") end
  local secs = ((job.finished or vim.uv.now()) - job.started) / 1000
  add(("%s on %s   %s   %.0fs"):format(job.name, job.instance, job.state, secs), nil,
    (job.state == "failed" or job.state == "not confirmed") and "DiagnosticError" or "Title")
  if not job.finished then
    add("x opens the page that cancels your running transactions")
    return
  end
  if job.id then add("Execution: " .. job.id, nil, "Comment") end
  for _, s in ipairs({ { "errors", "DiagnosticError" }, { "warnings", "DiagnosticWarn" }, { "logLines" } }) do
    local list = job.result and job.result[s[1]]
    if type(list) == "table" and #list > 0 then
      add("")
      add(s[1] .. ":", nil, "Directory")
      for _, l in ipairs(list) do add(tostring(l), nil, s[2]) end
    end
  end
  add("")
  add(job.text or "")
end

local function show()
  view.open("output", {
    render = render,
    keys = {
      x = { function()
        if job and not job.finished then
          vim.ui.open(require("nowsync.instance").url(job.instance) .. "/cancel_my_transactions.do")
        end
      end, "cancel running transactions in the browser" },
    },
  })
end

--- Run the current background file. With a range: put the selection in a new file first, then run it.
function M.run(opts)
  if range_text(opts) then return M.new(opts, false, function() M.run() end) end
  local file = vim.fs.normalize(vim.api.nvim_buf_get_name(0))
  local bg = path.background(file)
  if not bg then
    return util.warn("Only files in a background folder can be run. Select lines and use :'<,'>NowSync bg first.")
  end
  if bg.scope ~= "global" then
    return util.warn(("Not run: this file belongs to scope %s, but snu can only run scripts in global."):format(bg.scope))
  end
  if job and not job.finished then return util.warn("Another script is still running.") end
  if vim.bo.modified then vim.cmd.write() end
  local script = util.read_file(file)
  if not script or vim.trim(script) == "" then return util.warn("The script is empty.") end
  if not guard.confirm(bg.instance, "Run " .. vim.fs.basename(file) .. " (global scope)", { always = true, on = true }) then
    return util.warn("Not run.")
  end

  local this = { name = vim.fs.basename(file), instance = bg.instance, state = "running", started = vim.uv.now() }
  job = this
  show()
  local timer = vim.uv.new_timer()
  timer:start(1000, 1000, vim.schedule_wrap(function()
    if not this.finished then view.refresh("output") end
  end))
  -- Never repeated: after a timeout the script may still be running.
  errors.run_reviewed("The script", { "run", "--instance", bg.instance, "--json" }, { stdin = script }, function(ok, data, res)
    timer:stop()
    timer:close()
    this.finished = vim.uv.now()
    if ok then
      data = data or {}
      this.result, this.id = data, data.executionId
      this.text = data.stdout or data.output or ""
      this.state = data.status == "failed" and "failed" or "completed"
      if this.state == "failed" then util.error("The script failed on " .. bg.instance .. ".") end
    else
      local e = errors.notify("Script", data, res, { write = true })
      this.state = e.state == "unconfirmed" and "not confirmed" or e.state
      this.text = e.text .. (e.state == "unconfirmed" and "\nIt may still be running; nowsync will not run it again." or "")
    end
    view.refresh("output")
  end)
end

function M.output() show() end

return M
