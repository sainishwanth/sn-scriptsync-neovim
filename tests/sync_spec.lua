-- :w, push, refresh: data-safety behaviour.
local eq, ok = T.eq, T.ok
local SI = "irmdev/global/sys_script_include/MyUtils.script.js"

-- final newline is preserved both ways
T.fresh({ conflict_check = false })
local f = T.file(SI, "var a = 1;")
vim.cmd.edit(f)
vim.cmd("silent write")
eq(":w adds no newline", T.read(f), "var a = 1;")
ok(":w pushes once", T.wait(function() return #T.calls("record update") == 1 end))
eq("pushed content is the snapshot", T.calls("record update")[1].stdin, "var a = 1;")
ok("push names the instance", T.calls("record update")[1].line:find("--instance irmdev", 1, true))
ok("success is reported", T.wait(function() return T.noted("Pushed") end))

-- non-record files never push
T.fresh()
for _, rel in ipairs({ "irmdev/x_app/sp_widget/W/_test_urls.txt", "irmdev/global/background/a.bg.js",
  "irmdev/global/flow_action_scripts/A.script.js" }) do
  vim.cmd.edit(vim.fn.fnameescape(T.file(rel, "x")))
  vim.cmd("silent write")
end
T.settle()
eq("no push for non-record files", #T.calls(), 0)

-- two quick saves to one record never overlap and end on the latest content
T.fresh({ conflict_check = false })
f = T.file(SI, "one")
T.rules({ { match = "record update", delay = 250, once = true } })
vim.cmd.edit(f)
vim.cmd("silent write")
T.wait(function() return require("nowsync.queue").counts().syncing == 1 end)
for _, text in ipairs({ "two", "three" }) do
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { text })
  vim.cmd("silent write")
  T.settle(20)
end
T.wait(function() return #T.calls("record update") == 2 end)
T.settle()
local c = T.calls("record update")
eq("saves collapse to the latest", #c, 2)
eq("first content", c[1].stdin, "one")
eq("last content", c[2].stdin, "three")
ok("pushes do not overlap", c[2].t0 >= c[1].t1)

-- E_VERIFY_FAILED is unconfirmed, not failed, and not retried
T.fresh({ conflict_check = false })
f = T.file(SI)
T.rules({ { match = "record update",
  err = 'reconnected to bridge\n{"status":"error","code":"E_VERIFY_FAILED","error":"mismatch","details":null}' } })
vim.cmd.edit(f)
vim.cmd("silent write")
ok("verify failure reported", T.wait(function() return T.noted("not confirmed") end))
ok("not called a failed push", not T.noted("Push failed"))
T.settle()
eq("no retry", #T.calls("record update"), 1)
eq("kept as unconfirmed", require("nowsync.queue").get(f).state, "unconfirmed")

-- review: poll for the result, never resend
T.fresh({ conflict_check = false })
f = T.file(SI)
T.rules({
  { match = "record update", err = { code = "E_REVIEW_PENDING", error = "wait", details = { reviewId = "rev_1" } } },
  { match = "review result", once = true, err = { code = "E_REVIEW_PENDING", error = "wait", details = { reviewId = "rev_1" } } },
  { match = "review result", out = { reviewId = "rev_1", command = "update_record", success = true, verified = true,
    field = "script", persisted = { script = "var a;" } } },
})
require("nowsync.sync").push(f)
ok("approved write leaves the queue", T.wait(function()
  return #T.calls("review result") == 2 and not require("nowsync.queue").get(f)
end))
eq("write sent once", #T.calls("record update"), 1)

-- production prompt
T.fresh({ conflict_check = false })
f = T.file("irm/global/sys_script_include/MyUtils.script.js")
require("nowsync.sync").push(f)
T.settle()
eq("prompted", #T.prompts, 1)
eq("default is no", #T.calls("record update"), 0)
eq("kept as held", require("nowsync.queue").get(f).state, "held")
require("nowsync.sync").push(f, { force = true })
T.settle()
eq("push! still asks", #T.prompts, 2)
T.answers = { 2 }
require("nowsync.sync").push(f)
ok("pushed after yes", T.wait(function() return #T.calls("record update") == 1 end))

-- the confirmed snapshot is what gets sent, even if the file changes behind the prompt
T.fresh({ conflict_check = false })
f = T.file("irm/global/sys_script_include/MyUtils.script.js", "confirmed")
local real = vim.fn.confirm
vim.fn.confirm = function() T.write(f, "sneaky") return 2 end
require("nowsync.sync").push(f)
vim.fn.confirm = real
ok("sent", T.wait(function() return #T.calls("record update") == 1 end))
eq("snapshot sent", T.calls("record update")[1].stdin, "confirmed")
ok("later content stays queued", T.wait(function()
  local e = require("nowsync.queue").get(f)
  return e and e.state == "changed"
end))

-- refresh touches one field only
T.fresh()
local css = T.file("irmdev/x_app/sp_widget/W/css.scss", "local edit")
local tpl = T.file("irmdev/x_app/sp_widget/W/template.html", "old")
T.rules({ { match = "record get", out = { table = "sp_widget", record = { template = "<b>new</b>" } } } })
vim.cmd.edit(tpl)
T.answers = { 2 }
require("nowsync.sync").refresh(tpl)
ok("field refreshed", T.wait(function() return T.read(tpl) == "<b>new</b>" end))
eq("sibling untouched", T.read(css), "local edit")
ok("asks for one field", T.calls("record get")[1].line:find("--fields template", 1, true))
eq("no whole-record pull", #T.calls("pull"), 0)

-- refresh asks before dropping local edits; an unreadable field is not an empty one
T.fresh()
f = T.file(SI, "mine")
T.rules({ { match = "record get", out = { record = { script = "theirs" } } } })
vim.cmd.edit(f)
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "unsaved" })
require("nowsync.sync").refresh(f)
ok("asked", T.wait(function() return #T.prompts == 1 end))
T.settle()
eq("file kept", T.read(f), "mine")
T.fresh()
f = T.file(SI, "mine")
T.rules({ { match = "record get", out = { record = { sys_id = T.ID } } } })
require("nowsync.sync").refresh(f)
ok("unreadable reported", T.wait(function() return T.noted("could not be read") end))
eq("unreadable field does not blank the file", T.read(f), "mine")

-- a refresh that can't write the file is reported and keeps the queue entry
T.fresh()
f = T.file(SI, "mine")
T.rules({ { match = "record get", out = { record = { script = "theirs" } } } })
require("nowsync.queue").add(f)
T.answers = { 2 }
local util, real_write = require("nowsync.util"), require("nowsync.util").write_file
util.write_file = function(p, ...)
  if p == f then return false, "disk full" end
  return real_write(p, ...)
end
require("nowsync.sync").refresh(f)
ok("write failure reported", T.wait(function() return T.noted("disk full") end))
ok("no success message", not T.noted("Refreshed"))
ok("still queued", require("nowsync.queue").get(f))
eq("file unchanged", T.read(f), "mine")
util.write_file = real_write
if vim.uv.fs_stat("/dev/full") then
  local wrote = util.write_file("/dev/full", "x")
  eq("a full disk is not a successful write", wrote, false)
end

-- refresh! keeps what is typed while the pull runs, and still replaces what the user agreed to drop
T.fresh()
f = T.file(SI, "mine")
local pulled = { match = "pull", delay = 400, write = { [f] = "theirs" },
  out = { records = { { sys_id = T.ID, files = { { path = SI, action = "updated", field = "script" } } } } } }
T.rules({ pulled })
vim.cmd.edit(f)
require("nowsync.sync").refresh_record(f)
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "typed meanwhile" })
ok("told about kept edits", T.wait(function() return T.noted("Kept your unsaved edits") end))
eq("typed text kept", vim.api.nvim_get_current_line(), "typed meanwhile")
eq("disk has the instance version", T.read(f), "theirs")
T.notes, T.answers = {}, { 2 }
require("nowsync.sync").refresh_record(f)
ok("second refresh done", T.wait(function() return T.noted("Refreshed 1 file") end))
eq("agreed edits replaced", vim.api.nvim_get_current_line(), "theirs")
ok("nothing kept", not T.noted("Kept your unsaved edits"))

-- browser URLs
T.fresh()
f = T.file("irmdev/x_app/sp_widget/W/css.scss")
require("nowsync.sync").open_in_browser(f)
eq("widget editor", T.opened[1], "https://irmdev.service-now.com/sp_config?id=widget_editor&sys_id=" .. T.ID)
T.write(T.root .. "/irmdev/_settings.json", '{"name":"irmdev","url":"https://dev.acme.com/"}')
require("nowsync.sync").open_in_browser(T.file(SI))
eq("stored url", T.opened[2], "https://dev.acme.com/sys_script_include.do?sys_id=" .. T.ID)

-- browser clicks: half-written log lines are not lost
T.fresh({ open_on_push = true })
f = T.file(SI)
local log = assert(io.open(T.log, "a"))
require("nowsync.watch").drain()
log:write("[snu] Saved irmdev/global/sys_scr") log:flush()
require("nowsync.watch").drain()
log:write("ipt_include/MyUtils.script.js (pushed from irmdev)\n[snu] Saved ../../etc/passwd (pushed from x)\n") log:close()
require("nowsync.watch").drain()
ok("clicked file opened", T.wait(function() return vim.fs.normalize(vim.api.nvim_buf_get_name(0)) == f end))
