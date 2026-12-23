-- Pending Saves, save detection, outside changes and sync_delay.
local eq, ok = T.eq, T.ok
local D = "irmdev/global/sys_script_include/"

-- :wa queues, :w pushes
T.fresh({ conflict_check = false })
local q = require("nowsync.queue")
local a, b = T.file(D .. "A.script.js", "a", T.ID), T.file(D .. "B.script.js", "b", T.ID2)
for _, f in ipairs({ a, b }) do
  vim.cmd.edit(f)
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "changed" })
end
vim.cmd("silent wall")
T.settle()
eq(":wa pushes nothing", #T.calls("record update"), 0)
eq(":wa holds both", { q.get(a).state, q.get(b).state }, { "held", "held" })

-- a typed :wa with one modified buffer is still a save-all
require("nowsync.save").on_cmdline("silent! wa")
vim.cmd("silent write")
T.settle()
eq("typed :wa with one file", #T.calls("record update"), 0)
for line, all in pairs({ ["w"] = false, ["wq"] = false, ["wqa"] = true, ["xa"] = true, ["write"] = false }) do
  local save = require("nowsync.save")
  save.on_cmdline(line)
  local calls = #T.calls("record update")
  vim.cmd("silent write")
  T.settle(400)
  eq(":" .. line, #T.calls("record update") > calls, not all)
end

-- the queue view: sync all groups fields of one record into one request
T.fresh({ conflict_check = false })
q = require("nowsync.queue")
local css = T.file("irmdev/x_app/sp_widget/W/css.scss", "body{}")
local tpl = T.file("irmdev/x_app/sp_widget/W/template.html", "<b/>")
q.add(css, { held = true })
q.add(tpl, { held = true })
vim.cmd("NowSync queue")
local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
ok("view lists the files", text:find("sp_widget/W.css", 1, true) and text:find("held", 1, true))
vim.api.nvim_feedkeys("S", "x", false)
ok("one batch request", T.wait(function() return #T.calls("record update-batch") == 1 end))
eq("both fields", vim.json.decode(T.calls("update-batch")[1].stdin), { css = "body{}", template = "<b/>" })
ok("queue empties", T.wait(function() return #q.list() == 0 end))
ok("view redraws", T.wait(function()
  return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find("Nothing to sync", 1, true)
end))

-- a batch whose read-back differs is not confirmed
T.fresh({ conflict_check = false })
q = require("nowsync.queue")
css, tpl = T.file("irmdev/x_app/sp_widget/W/css.scss", "body{}"), T.file("irmdev/x_app/sp_widget/W/template.html", "<b/>")
T.rules({ { match = "update-batch", out = { success = true, persisted = { css = "", template = "<b/>" } } } })
q.sync({ css, tpl })
ok("mismatch noticed", T.wait(function() return T.noted("not confirmed") end))
eq("kept", q.get(css).state, "unconfirmed")

-- one prompt per instance, not per file
T.fresh({ conflict_check = false })
q = require("nowsync.queue")
a, b = T.file("irm/global/sys_script_include/A.script.js", "a", T.ID), T.file("irm/global/sys_script_include/B.script.js", "b", T.ID2)
T.answers = { 2 }
q.add(a, { held = true })
q.add(b, { held = true })
q.sync_all()
ok("both sent", T.wait(function() return #T.calls("record update") == 2 end))
eq("one prompt", #T.prompts, 1)

-- remove is refused in flight; answers after a clear are ignored
T.fresh({ conflict_check = false })
q = require("nowsync.queue")
a = T.file(D .. "A.script.js")
T.rules({ { match = "record update", delay = 200, err = { code = "E_ACL", error = "no" } } })
q.sync({ a })
eq("remove refused", q.remove(a), false)
q.clear()
T.wait(function() return #T.calls() == 1 end)
T.settle()
eq("cleared stays empty", #q.list(), 0)

-- an edit made during a push stays queued
T.fresh({ conflict_check = false })
q = require("nowsync.queue")
a = T.file(D .. "A.script.js", "1")
T.rules({ { match = "record update", delay = 150 } })
q.sync({ a })
T.write(a, "2")
ok("kept as changed", T.wait(function() return q.get(a) and q.get(a).state == "changed" end))

-- disconnected: nothing was sent, file is held
T.fresh({ conflict_check = false })
q = require("nowsync.queue")
a = T.file(D .. "A.script.js", "1")
T.rules({ { match = "record update", err = { code = "E_BROWSER_DISCONNECTED", error = "x", details = { guidance = { "g" } } } } })
q.sync({ a })
ok("explains /token", T.wait(function() return T.noted("/token") end))
eq("held", q.get(a).state, "held")

-- unsent files survive a restart, held
T.fresh()
q = require("nowsync.queue")
a = T.file(D .. "A.script.js", "1")
q.add(a, { held = true, reason = "r" })
q.persist()
q.teardown()
q.restore()
eq("restored as held", q.get(a).state, "held")
q.clear()
T.settle(50)
q.teardown()
q.restore()
eq("a cleared queue stays cleared", q.get(a), nil)

-- outside changes
local function monitored(opts)
  T.fresh({ conflict_check = false, auto_start_bridge = false })
  local dir = {
    dev = T.file(D .. "A.script.js", "1"),
    prod = T.file("irm/global/sys_script_include/P.script.js", "1"),
  }
  for k, v in pairs(opts or {}) do require("nowsync.config").options[k] = v end
  local m = require("nowsync.monitor")
  m.start()
  T.wait(function() return m.watching() >= 7 end)
  T.settle(50)
  return dir, require("nowsync.queue")
end

-- the first start, before the workspace exists
T.fresh()
local first = T.root .. "/new/ws"
require("nowsync.config").options.root = first
require("nowsync.monitor").start()
ok("a missing workspace is watched", T.wait(function() return require("nowsync.monitor").watching() == 1 end))
vim.fn.mkdir(first .. "/irmdev/global/sys_script_include", "p")
ok("new folders are followed", T.wait(function() return require("nowsync.monitor").watching() == 4 end))

local f
f, q = monitored()
T.write(f.dev, "2")
ok("outside change is queued", T.wait(function() return q.get(f.dev) and q.get(f.dev).state == "pending" end))
eq("not pushed with sync_delay 0", #T.calls("record update"), 0)
T.write(f.prod, "2")
ok("production change is held", T.wait(function() return q.get(f.prod) and q.get(f.prod).state == "held" end))

-- editor saves, pulls and browser clicks are not outside changes
f, q = monitored()
vim.cmd.edit(f.dev)
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "mine" })
vim.cmd("silent write")
T.wait(function() return #T.calls("record update") == 1 and not q.get(f.dev) end)
T.settle(500)
eq("own save not queued", q.get(f.dev), nil)
T.write(f.dev, "from browser")
T.write(T.log, "[snu] Saved " .. D .. "A.script.js (pushed from irmdev)\n")
T.settle(700)
eq("browser click not queued", q.get(f.dev), nil)
T.rules({ { match = "pull", delay = 400, write = { [f.dev] = "pulled" },
  out = { records = { { files = { { path = D .. "A.script.js", action = "updated" } } } } } } })
require("nowsync.sync").pull("sys_script_include", "name=A")
T.wait(function() return T.noted("Pulled 1") end)
T.settle(500)
eq("pull not queued", q.get(f.dev), nil)

-- files in new folders are watched; a file without sys_id waits for :NowSync create
f, q = monitored()
local new = T.root .. "/" .. D:gsub("sys_script_include", "sys_ui_script") .. "N.script.js"
T.write(new, "1")
T.settle(500)
T.write(new, "2")
ok("new file needs create", T.wait(function() return q.get(new) and q.get(new).state == "new" end))
eq("never created automatically", #T.calls("artifact"), 0)

-- sync_delay: dev is pushed, production never is and never prompts
f, q = monitored({ sync_delay = 0.3 })
T.write(f.dev, "auto")
T.write(f.prod, "auto")
ok("auto-sync pushes dev", T.wait(function() return #T.calls("record update") == 1 end))
T.settle(800)
eq("only one push", #T.calls("record update"), 1)
ok("it was the dev one", T.calls("record update")[1].line:find("--instance irmdev", 1, true))
eq("production still held", q.get(f.prod).state, "held")
eq("no prompt from a timer", #T.prompts, 0)

-- even a direct auto request refuses production
q.sync({ f.prod }, { auto = true })
T.settle(200)
eq("auto sync of production refused", #T.calls("record update"), 1)

-- a failure pauses the timer
f, q = monitored({ sync_delay = 0.2 })
T.rules({ { match = "record update", err = { code = "E_ACL", error = "no" } } })
T.write(f.dev, "x")
ok("failed", T.wait(function() return q.get(f.dev) and q.get(f.dev).state == "failed" end))
ok("paused", q.paused)
T.write(f.dev, "y")
T.settle(900)
eq("not retried by the timer", #T.calls("record update"), 1)

-- pause and resume
f, q = monitored({ sync_delay = 0.4 })
T.write(f.dev, "x")
T.wait(function() return q.deadline ~= nil end)
q.pause()
T.settle(700)
eq("paused: nothing sent", #T.calls("record update"), 0)
q.resume()
ok("resumed", T.wait(function() return #T.calls("record update") == 1 end))

-- statusline
T.fresh()
require("nowsync.queue").add(T.file(D .. "A.script.js"), { held = true })
ok("statusline counts", require("nowsync").statusline():find("1 pending", 1, true))
