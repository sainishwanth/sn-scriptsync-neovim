local ok, eq = T.ok, T.eq
local dir = "irmdev/global/sys_script_include/"
local offline = { code = "E_BROWSER_DISCONNECTED", details = { guidance = { "connect" } } }
local function ping(inst)
  require("nowsync.util").snu({ "query", "incident", "--instance", inst, "--json" }, {}, function() end)
  T.settle()
end

T.fresh({ conflict_check = false })
local q = require("nowsync.queue")
local a = T.file(dir .. "A.script.js")
local b = T.file(dir .. "B.script.js", "two", T.ID2)
local other = T.file("otherdev/global/sys_script_include/C.script.js")
local held = T.file(dir .. "D.script.js")
q.add(held, { held = true, reason = "saved together with other files" })
T.rules({ { match = "record update", err = offline } })
q.sync({ a, b, other })
ok("disconnected", T.wait(function() return not q.busy() and T.noted("ScriptSync") end))
ok("guidance", T.noted("/token in the SN Utils slash box") and T.noted("keep the helper tab open"))
q.persist()
q.teardown()
q.restore()
T.rules({})
T.picks = { "Later" }
ping("irmdev")
ping("irmdev")
eq("once per group", #T.prompts, 1)
ok("only disconnected on this instance", T.prompts[1]:find("2 files were not sent while disconnected"))
eq("no implicit retry", #T.calls("record update"), 3)
T.picks = { "Send now" }
local rel = "otherdev/global/sys_script_include/X.script.js"
T.file(rel, "click", T.ID2)
T.write(T.log, "[snu] Saved " .. rel .. " (pushed from otherdev)\n")
require("nowsync.watch").drain()
ok("click offers", T.wait(function() return not q.get(other) end))
eq("only other sent", { #T.calls("record update"), #q.list() }, { 4, 3 })

T.fresh()
q = require("nowsync.queue")
a = T.file(dir .. "A.script.js")
T.rules({ { match = "record get", err = offline } })
q.sync({ a })
ok("conflict read offline", T.wait(function() return q.get(a).disconnected end))
T.picks = { "Send now" }
T.rules({ { match = "record get", out = { record = { script = "different" } } } })
ping("irmdev")
ok("retry still checks conflicts", T.wait(function() return #T.prompts == 2 and q.get(a).held end))
ping("irmdev")
eq("conflicts excluded", { #T.prompts, #T.calls("record update") }, { 2, 0 })

T.fresh({ conflict_check = false })
q = require("nowsync.queue")
a = T.file(dir .. "A.script.js")
T.rules({ { match = "record update", err = { code = "E_BROWSER_DISCONNECTED" } } })
q.sync({ a })
ok("lost answer", T.wait(function() return q.get(a).state == "unconfirmed" end))
ping("irmdev")
eq("no offer for uncertain writes", #T.prompts, 0)

T.fresh({ conflict_check = false })
q = require("nowsync.queue")
a = T.file("irm/global/sys_script_include/A.script.js")
T.answers = { 2 }
T.rules({ { match = "record update", err = offline } })
q.sync({ a })
ok("offline on production", T.wait(function() return q.get(a).disconnected end))
T.picks = { "Send now" }
ping("irm")
eq("production still asks", { #T.prompts, #T.calls("record update"), q.get(a).state }, { 3, 1, "held" })

T.fresh({ conflict_check = false })
q = require("nowsync.queue")
a = T.file(dir .. "A.script.js")
T.rules({ { match = "record update", err = { code = "E_TOKEN_EXPIRED" } } })
q.sync({ a })
ok("expired session held", T.wait(function() return q.get(a).disconnected end))
T.rules({ { match = "context", out = { serviceNowReady = true, auth = { instance = "irmdev" } } } })
T.picks = { "Show queue" }
vim.cmd("NowSync status")
ok("context opens queue on request", T.wait(function() return vim.api.nvim_get_current_line():find("Pending Saves") end))
eq("show queue sends nothing", #T.calls("record update"), 1)
T.settle()

T.fresh({ conflict_check = false })
q = require("nowsync.queue")
a = T.file(dir .. "A.script.js")
T.rules({ { match = "record update", err = offline } })
q.sync({ a })
ok("offline", T.wait(function() return q.get(a).disconnected end))
local old, late = vim.ui.select
vim.ui.select = function(_, _, cb) late = cb end
ping("irmdev")
ok("offer shown", late)
q.add(a, { held = true, reason = "saved together with other files" })
late("Send now")
vim.ui.select = old
T.settle()
eq("late offer cannot release another hold", #T.calls("record update"), 1)
