-- Regressions: ways local work or a queue entry could be lost, or a write could go to the wrong place.
local eq, ok = T.eq, T.ok
local SI = "irmdev/global/sys_script_include/"
local repo = vim.fn.getcwd()

local function backups()
  local out = {}
  for _, f in ipairs(vim.fn.glob(vim.fn.stdpath("state") .. "/nowsync/backup/*", true, true)) do
    if vim.fn.filereadable(f) == 1 then table.insert(out, T.read(f)) end
  end
  table.sort(out)
  return out
end
local function click(rel, text)
  T.write(T.root .. "/" .. rel, text)
  local fd = assert(io.open(T.log, "a"))
  fd:write("[snu] Saved " .. rel .. " (pushed from irmdev)\n")
  fd:close()
  require("nowsync.watch").drain()
end
local function idle()
  T.settle(50)
  T.wait(function() return not require("nowsync.queue").busy() end)
end

-- a browser click over a failed :w keeps a copy of the unpushed text
T.fresh({ conflict_check = false, open_on_push = true })
require("nowsync.watch").drain()
local f = T.file(SI .. "A.script.js", "server")
T.rules({ { match = "record update", err = { code = "E_ACL", error = "no" } } })
vim.cmd.edit(f)
vim.bo.fixendofline = false
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "my work" })
vim.cmd("silent write")
local mine = T.read(f)
idle()
eq("push failed", require("nowsync.queue").get(f).state, "failed")
click(SI .. "A.script.js", "browser 1")
eq("copy of the unpushed text", backups(), { mine })
ok("the user is told where", T.wait(function() return T.noted("Your unpushed version is in") end))

-- a second click in the same second does not replace the first copy
T.rules({ { match = "record update", err = { code = "E_ACL", error = "no" } } })
T.write(f, "more work")
require("nowsync.queue").sync({ f })
idle()
click(SI .. "A.script.js", "browser 2")
eq("both copies kept", #backups(), 2)

-- a click while the push is still running
T.fresh({ conflict_check = false, open_on_push = true })
require("nowsync.watch").drain()
f = T.file(SI .. "A.script.js", "in flight")
T.rules({ { match = "record update", delay = 200 } })
require("nowsync.queue").sync({ f })
click(SI .. "A.script.js", "browser 3")
ok("copy of text that is being sent", vim.tbl_contains(backups(), "in flight"))
idle()

-- :w other/path is about the file that was written, not the buffer's own file
T.fresh({ conflict_check = false })
f = T.file(SI .. "A.script.js", "A on disk")
local b = T.file(SI .. "B.script.js", "B on disk", T.ID2)
vim.cmd.edit(f)
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "for B" })
vim.cmd("silent write! " .. b)
ok("one push", T.wait(function() return #T.calls("record update") == 1 end))
idle()
local c = T.calls("record update")
eq("only one", #c, 1)
ok("to the record of the written file", c[1].line:find(T.ID2, 1, true))
eq("with its content", c[1].stdin, T.read(b))
eq("the buffer's file is not queued", require("nowsync.queue").get(f), nil)
vim.cmd("silent write " .. T.root .. "/" .. SI .. "scratch.script.js")
vim.cmd("silent write! " .. vim.fn.tempname())
T.settle(200)
eq("unmapped or outside: nothing sent", #T.calls("record update"), 1)
eq("unmapped: waits for create", require("nowsync.queue").get(T.root .. "/" .. SI .. "scratch.script.js").state, "new")

-- instance names
T.fresh()
local safe = require("nowsync.path").is_safe_instance
for _, n in ipairs({ "irmdev", "irmuat", "acmetest", "acmeqa", "IRMDEV", "acme-dev", "acmedev2", "acme-uat-01", "dev12345",
  "acmesandbox", "acmestg", "dev", "test" }) do
  eq(n .. " is safe", safe(n), true)
end
for _, n in ipairs({ "irm", "latestcorp", "qantas", "qatarenergy", "devonprod", "testronicprod", "situated", "acmelatest",
  "contest", "protest2", "devon", "acme", "acme-dev-prod", "test-valley", "acmedevprod", "acmeprod2", "12345", "" }) do
  eq(n .. " is not safe", safe(n), false)
end
require("nowsync.config").options.safe_instance_patterns = { "acmelatest", "^dev%-acme$", "Lab" }
eq("configured names", { safe("acmelatest"), safe("dev-acme"), safe("acmelab"), safe("dev-acme2"), safe("irmdev") },
  { true, true, true, false, false })
-- and the prompt follows
T.fresh()
require("nowsync.queue").sync({ T.file("devonprod/global/sys_script_include/A.script.js") })
T.settle()
eq("asks", { #T.prompts, #T.calls("record update") }, { 1, 0 })

-- opening a search hit asks before replacing a local file that was never sent
local function hit(content, field)
  T.fresh()
  local file = T.file(SI .. "New.script.js", content, false)
  T.rules({ { match = "pull", write = { [file] = "instance" },
    out = { records = { { sys_id = T.ID, files = { { path = SI .. "New.script.js", action = "updated" } } } } } } })
  return file, function() require("nowsync.scope").open_field("irmdev", "sys_script_include", T.ID, field) end
end
local open
f, open = hit("unsent", "script")
open()
T.settle(200)
eq("asked, default keeps the file", { #T.prompts, T.read(f), #T.calls("pull") }, { 1, "unsent", 0 })
require("nowsync.queue").add(f)
T.answers = { 2 }
open()
ok("pulled after yes", T.wait(function() return vim.fs.normalize(vim.api.nvim_buf_get_name(0)) == f end))
eq("replaced and no longer queued", { T.read(f), require("nowsync.queue").get(f) }, { "instance", nil })
f, open = hit("", "script")
open()
ok("an empty file needs no question", T.wait(function() return T.read(f) == "instance" end))
eq("no prompt", #T.prompts, 0)
f, open = hit("x", "script")
T.write(f, "")
T.write(T.root .. "/" .. SI .. "New.description.txt", "unsent, other field")
T.file(SI .. "Other.script.js", "queued, other record", T.ID2)
require("nowsync.queue").add(T.root .. "/" .. SI .. "Other.script.js", { held = true })
open()
ok("files the pull can't touch are not asked about", T.wait(function() return T.read(f) == "instance" end))
eq("no prompt for them", #T.prompts, 0)

-- the saved queue follows every change
local state = vim.fn.stdpath("state") .. "/nowsync/queue.json"
local function saved(file)
  local all = require("nowsync.util").read_json(state) or {}
  return all[file] ~= nil
end
T.fresh({ conflict_check = false })
T.settle(50)
local q = require("nowsync.queue")
f = T.file(SI .. "A.script.js", "1")
q.add(f, { held = true, reason = "why" })
T.settle(50)
ok("saved on add", saved(f))
q.teardown() -- as if this Neovim had died
q.restore()
ok("still saved right after restore", saved(f))
eq("reason survives", q.get(f).reason, "why")
T.rules({ { match = "record update", delay = 200 } })
q.sync({ f })
T.settle(50)
ok("saved while in flight", saved(f))
T.wait(function() return q.get(f) == nil end)
T.settle(50)
eq("gone once pushed", saved(f), false)
q.add(f, { held = true })
q.remove(f)
T.settle(50)
eq("gone when removed", saved(f), false)

-- files of older versions hold plain strings; other workspaces are left alone
T.write(state, vim.json.encode({ [f] = "old reason", ["/elsewhere/irmdev/global/t/B.script.js"] = "other" }))
q.restore()
eq("old format", { q.get(f).state, q.get(f).reason }, { "held", "old reason" })
ok("other workspace kept", saved("/elsewhere/irmdev/global/t/B.script.js"))
q.clear()
T.settle(50)

-- a second Neovim: its entries stay its own while it runs and are taken over when it is killed
local init = T.stub .. "/init.lua"
T.write(init, ([[
  vim.opt.rtp:prepend(%q)
  require("nowsync").setup({ root = %q, auto_start_bridge = false, open_on_push = false, monitor_external = false, log_file = %q })
  require("nowsync.queue").add(%q, { held = true, reason = "from the other one" })
]]):format(repo, T.root, T.log, f))
local child = vim.system({ vim.v.progpath, "--headless", "-u", init }, {})
ok("the other one saves its queue", T.wait(function() return saved(f) end))
q.restore()
eq("not taken while it runs", q.get(f), nil)
q.add(T.file(SI .. "B.script.js", "b", T.ID2), { held = true })
q.persist()
ok("and not dropped by our own changes", saved(f))
child:kill(9)
child:wait(5000)
q.restore()
eq("taken over after a crash", q.get(f) and q.get(f).reason, "from the other one")
q.clear()
T.settle(50)

-- history: reading again fetches again
T.fresh()
f = T.file(SI .. "A.script.js", "mine")
vim.cmd.edit(f)
local function version(text)
  T.rules({
    { match = "query sys_update_xml", out = { records = { { sys_id = T.ID2, ["update_set.name"] = "Set", update_set = T.ID,
      ["update_set.state"] = "in progress", sys_updated_on = "2026-01-01 10:00:00" } } } },
    { match = "query sys_update_version", out = { records = vim.empty_dict() } },
    { match = "--fields payload", out = { record = { payload = ('<record_update><sys_script_include action="INSERT_OR_UPDATE">'
      .. "<script>%s</script><sys_id>%s</sys_id></sys_script_include></record_update>"):format(text, T.ID) } } },
  })
end
local function compared()
  vim.cmd("NowSync compare")
  T.wait(function() return vim.wo.diff end)
  vim.cmd("wincmd h")
  local text = vim.api.nvim_buf_get_lines(0, 0, 1, false)[1]
  vim.cmd("silent! tabonly | silent! only")
  vim.cmd.edit(f)
  vim.cmd("diffoff!")
  return text
end
version("one")
eq("first read", compared(), "one")
version("two")
eq("second read", compared(), "two")
local h, texts, e = require("nowsync.history"), {}, { table = "sys_update_xml", id = T.ID2 }
local info = require("nowsync.path").parse(f)
local before = #T.calls("--fields payload")
for i = 1, 2 do
  h.field_text(info, T.ID, e, "script", function(t) texts[i] = t end)
  T.wait(function() return texts[i] end)
end
eq("one listing reads an entry once", { #T.calls("--fields payload") - before, texts[2] }, { 1, "two" })

-- exit code 0 without proof is not a push
for name, out in pairs({
  ["empty output"] = "",
  ["no json"] = "done",
  ["bare success"] = { success = true },
  ["verified = false"] = { success = true, verified = false },
  ["verified = false with values"] = { success = true, verified = false, persisted = { script = "x" } },
  ["success = false"] = { success = false, persisted = { script = "x" } },
  ["other field"] = { success = true, persisted = { name = "x" } },
  ["other value"] = { success = true, verified = true, persisted = { script = "y" } },
}) do
  T.fresh({ conflict_check = false })
  f = T.file(SI .. "A.script.js", "x")
  T.rules({ { match = "record update", out = out } })
  require("nowsync.queue").sync({ f })
  idle()
  T.settle(50)
  local entry = require("nowsync.queue").get(f)
  eq(name .. ": kept", entry and entry.state, "unconfirmed")
  ok(name .. ": not called pushed", not T.noted("Pushed"))
end
for name, out in pairs({
  ["snu 0.6.9, one field"] = { success = true, updated = true, awaited = true, verified = true, field = "script",
    persisted = { script = "x" }, warnings = {} },
  ["snu 0.6.9, several fields"] = { success = true, awaited = true, fields = { "script" }, persisted = { script = "x" }, warnings = {} },
  ["value objects"] = { success = true, persisted = { script = { value = "x", display_value = "X" } } },
}) do
  T.fresh({ conflict_check = false })
  f = T.file(SI .. "A.script.js", "x")
  T.rules({ { match = "record update", out = out } })
  require("nowsync.queue").sync({ f })
  idle()
  T.settle(50)
  eq(name .. ": done", require("nowsync.queue").get(f), nil)
  ok(name .. ": reported", T.noted("Pushed"))
end

-- refresh asks unless the file is what this session last saw on the instance
T.fresh()
f = T.file(SI .. "A.script.js", "edited offline")
T.rules({ { match = "record get", out = { record = { script = "server 1" } } } })
local refresh = require("nowsync.sync").refresh
refresh(f)
ok("asked", T.wait(function() return #T.prompts == 1 end))
T.settle(50)
eq("kept by default", T.read(f), "edited offline")
T.answers = { 2 }
refresh(f)
ok("replaced after yes", T.wait(function() return T.read(f) == "server 1" end))
T.prompts = {}
T.rules({ { match = "record get", out = { record = { script = "server 2" } } } })
refresh(f)
ok("no local change: replaced", T.wait(function() return T.read(f) == "server 2" end))
eq("without a question", #T.prompts, 0)
T.write(f, "edited again")
refresh(f)
ok("asks again after an edit", T.wait(function() return #T.prompts == 1 end))
