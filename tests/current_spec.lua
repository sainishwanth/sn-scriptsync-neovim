local ok, eq = T.ok, T.eq
local q, a, b
local function fresh(opts)
  T.fresh(opts or { conflict_check = false })
  q = require("nowsync.queue")
  a = T.file("irmdev/global/sys_script_include/A.script.js", "mine")
  b = T.file("irmdev/x_app/sys_script_include/B.script.js", "second", T.ID2)
end

local function rules(id, name, flag, state)
  T.rules({
    { match = "query sys_user_preference", out = { records = { { name = "sys_update_set", value = id } } } },
    { match = "record get sys_update_set " .. id, out = { record = {
      name = name, state = state or "in progress", is_default = flag,
      ["application.name"] = "My App", ["application.scope"] = "x_app",
    } } },
    { match = "context", out = { serviceNowReady = true, auth = { instance = "irmdev" } } },
    { match = "query sys_update_set", out = { records = { { name = "New set", sys_id = T.ID2 } } } },
    { match = "record get sys_script_include", out = { record = { script = "other" } } },
  })
end

local function idle()
  ok("finished", T.wait(function() return not q.busy() end))
  T.settle(60)
end

fresh()
rules(T.ID, "Long name " .. ("z"):rep(50), "true")
vim.cmd.edit(a)
local line = require("nowsync").statusline
for _ = 1, 50 do line() end
ok("short marked set", T.wait(function() return line():find("irmdev ! Long name") and line():find("…") end))
eq("one preference read", #T.calls("sys_user_preference"), 1)
vim.cmd("NowSync status")
ok("status refresh", T.wait(function() return T.noted("Application: My App") and T.noted("State: in progress") end))
eq("explicit refresh", #T.calls("sys_user_preference"), 2)
q.sync({ a, b })
idle()
eq("one question and one read", { #T.prompts, #T.calls("sys_user_preference") }, { 1, 3 })
ok("mentions mismatch", T.prompts[1]:find("global") and T.prompts[1]:find("My App"))
eq("cancel holds both", { q.get(a).state, q.get(b).state, #T.calls("record update") }, { "held", "held", 0 })
T.picks = { "Save anyway" }
q.sync_all()
ok("both sent", T.wait(function() return #q.list() == 0 end))
q.sync({ a })
idle()
eq("session approval", { #T.prompts, #T.calls("record update") }, { 2, 3 })
rules(T.ID2, "Closed", "false", "complete")
q.sync({ a })
idle()
ok("another set asks", #T.prompts == 3 and q.get(a).reason:find("complete"))
rules(T.ID2, "Default", "false")
q.sync({ a })
idle()
eq("name alone is safe", { #T.prompts, #T.calls("record update") }, { 3, 4 })

fresh()
rules(T.ID, "Base", true)
q.sync({ a }, { auto = true })
idle()
ok("timer holds", q.get(a).reason:find("Default"))
q.sync({ b })
require("nowsync.save").on_exit()
eq("exit holds too", { #T.prompts, q.get(b).state }, { 0, "held" })

fresh()
rules(T.ID, "Base", true)
local old, answer = vim.ui.select
vim.ui.select = function(_, _, cb) answer = cb end
q.sync({ a })
ok("picker", T.wait(function() return answer end))
eq("held first", { q.get(a).state, q.busy() }, { "held", false })
q.clear()
answer("Save anyway")
vim.ui.select = old
T.settle()
eq("late answer ignored", #T.calls("record update"), 0)
T.picks = { "Switch update set", "New set" }
vim.cmd.edit(T.file("otherdev/global/sys_script_include/X.script.js"))
q.sync({ a })
ok("switch refresh", T.wait(function() return #T.calls("record get sys_update_set") == 3 end))
ok("switch targets original instance", T.calls("switch updateset")[1].line:find("--instance irmdev", 1, true))
eq("switch leaves held", q.get(a).state, "held")

fresh({})
rules(T.ID, "Base", true)
T.picks = { "Save anyway", "Overwrite" }
q.sync({ a })
ok("conflict follows set", T.wait(function() return not q.get(a) end))
eq("conflict rechecked", { #T.prompts, #T.calls("record get sys_script_include"), #T.calls("record update") }, { 2, 2, 1 })

fresh()
T.rules({ { match = "sys_user_preference", err = { code = "E_ACL" } } })
for _ = 1, 2 do q.sync({ a }) idle() end
local warnings = 0
for _, n in ipairs(T.notes) do if n.msg:find("could not be checked") then warnings = warnings + 1 end end
eq("fails open once", { warnings, #T.calls("record update") }, { 1, 2 })

fresh({ conflict_check = false, update_set_check = false })
rules(T.ID, "Base", true)
vim.cmd.edit(a)
q.sync({ a })
idle()
eq("disabled guard", { #T.prompts, #T.calls("record update") }, { 0, 1 })
ok("display still active", T.wait(function() return require("nowsync").statusline():find("! Base") end))

-- Clearing a queue during the check releases the record for a replacement save.
fresh()
T.rules({ { match = "query sys_user_preference", delay = 60 } })
q.sync({ a })
q.clear()
T.write(a, "replacement")
q.sync({ a })
idle()
eq("only replacement writes", { #T.calls("record update"), T.calls("record update")[1].stdin }, { 1, "replacement" })

-- A typed :wq may close just one window.
fresh()
rules(T.ID, "Base", true)
vim.cmd.edit(a)
require("nowsync.save").on_cmdline("wq")
vim.cmd("silent write")
ok("wq held", T.wait(function() return q.get(a) and q.get(a).state == "held" end))
eq("no picker for wq", #T.prompts, 0)

-- Different instances can finish in either order. Only one picker may be open.
fresh()
rules(T.ID, "Base", true)
local other = T.file("otherdev/global/sys_script_include/C.script.js")
local questions = {}
vim.ui.select = function(_, opts, cb) table.insert(questions, { prompt = opts.prompt, answer = cb }) end
q.sync({ a, other })
idle()
eq("one picker at a time", #questions, 1)
questions[1].answer("Save anyway")
ok("second picker", T.wait(function() return #questions == 2 end))
questions[2].answer("Cancel")
vim.ui.select = old
idle()
eq("same set id has separate permissions", { #T.calls("record update"), #q.list() }, { 1, 1 })
ok("right file held", questions[2].prompt:find(q.list()[1].info.instance, 1, true))

fresh()
rules(T.ID, "Base", true)
local prod = T.file("irm/global/sys_script_include/P.script.js", "approved")
T.answers = { 2 }
T.picks = { "Save anyway" }
q.sync({ prod })
T.write(prod, "later")
idle()
eq("production then set", { #T.prompts, T.calls("record update")[1].stdin, q.get(prod).state }, { 2, "approved", "changed" })
q.sync({ prod })
eq("approval never bypasses production", { #T.prompts, #T.calls("record update") }, { 3, 1 })

-- A refresh may leave LF locally for a CRLF field. A real :w must be a no-op.
fresh({})
local fix = T.file("irmdev/global/sys_script_fix/Repair.script.js", "one\ntwo\n")
local function default_rules(extra)
  local list = {
    { match = "query sys_user_preference", out = { records = { { name = "sys_update_set", value = T.ID } } } },
    { match = "record get sys_update_set", out = { record = {
      name = "Default", state = "in progress", is_default = "true",
    } } },
  }
  T.rules(vim.list_extend(list, extra))
end
local function field(value)
  return { match = "record get sys_script_fix", out = { record = { script = value } } }
end
default_rules({ field("one\r\ntwo\r\n") })
vim.cmd.edit(fix)
vim.cmd("silent write")
ok("unchanged under Default", T.wait(function() return T.noted("already there, nothing written") end))
eq("one comparison, no prompt or write", { #T.calls("record get sys_script_fix"), #T.prompts,
  #T.calls("record update"), #q.list() }, { 1, 0, 0, 0 })

-- The first question is about the set. Another edit during the picker must still be caught.
local first = field("one\r\ntwo\r\n")
first.once = true
default_rules({ first, field("changed elsewhere") })
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "mine" })
T.picks = { "Save anyway", "Cancel" }
vim.cmd("silent write")
ok("both pickers", T.wait(function() return #T.prompts == 2 end))
ok("set before conflict", T.prompts[1]:find("Default") and T.prompts[2]:find("Conflict"))
eq("intervening edit held", { q.get(fix).state, #T.calls("record update") }, { "held", 0 })

-- One unchanged field and one changed field in a batch.
fresh({})
local css = T.file("irmdev/global/sp_widget/W/css.scss", "a\nb")
local script = T.file("irmdev/global/sp_widget/W/script.js", "mine")
default_rules({ { match = "record get sp_widget", out = { record = { css = "a\r\nb", script = "other" } } } })
q.sync({ css, script })
idle()
eq("only changed field held", { #T.prompts, #T.calls("record get sp_widget"), q.get(css), q.get(script).state },
  { 1, 1, nil, "held" })

-- A disconnected comparison is eligible for reconnect, even on Default.
fresh({})
default_rules({ { match = "record get sys_script_include", err = { code = "E_BROWSER_DISCONNECTED" } } })
q.sync({ a })
idle()
ok("offline before selection question", q.get(a).disconnected and #T.prompts == 0)
rules(T.ID, "Default", true)
T.picks = { "Send now", "Save anyway", "Cancel" }
vim.cmd("NowSync status")
ok("reconnect, set, conflict", T.wait(function() return #T.prompts == 3 end))
ok("questions in order", T.prompts[1]:find("disconnected") and T.prompts[2]:find("Default")
  and T.prompts[3]:find("Different"))
eq("retry still held", { q.get(a).state, #T.calls("record update") }, { "held", 0 })
T.settle()

-- The preference changes immediately after a successful switch.
fresh()
vim.cmd.edit(a)
rules(T.ID, "Default", true)
line = require("nowsync").statusline
ok("cached Default", T.wait(function() return line():find("! Default") end))
rules(T.ID2, "New set", false)
T.picks = { "New set" }
vim.cmd("NowSync switch updateset New")
ok("switch replaces cached name", T.wait(function() return line():find("New set") and not line():find("!") end))
eq("switch refreshed once", { #T.calls("switch updateset"), #T.calls("sys_user_preference") }, { 1, 2 })

-- A safe set is looked up once; later saves only check that it is still selected.
fresh()
rules(T.ID, "Story", "false")
for _ = 1, 2 do q.sync({ a }) idle() end
eq("details reused", { #T.calls("sys_user_preference"), #T.calls("record get sys_update_set"), #T.calls("record update") },
  { 2, 1, 2 })

-- :wq on an instance that is not dev/test still asks.
fresh()
rules(T.ID, "Story", "false")
prod = T.file("irm/global/sys_script_include/Q.script.js", "x")
vim.cmd.edit(prod)
require("nowsync.save").on_cmdline("wq")
vim.cmd("silent write")
ok("production question at :wq", T.wait(function() return #T.prompts == 1 end))

-- A picker that throws does not block later questions.
fresh()
local shown
vim.ui.select = function() error("broken picker") end
require("nowsync.prompt").select({ "a" }, {}, function() end)
ok("failure reported", T.wait(function() return T.noted("could not be shown") end))
vim.ui.select = function(_, _, cb) shown = true cb(nil) end
require("nowsync.prompt").select({ "a" }, {}, function() end)
ok("next question shown", T.wait(function() return shown end))
vim.ui.select = old
