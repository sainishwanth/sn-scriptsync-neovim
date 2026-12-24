-- create, background scripts, scope, search, metadata, switch, screenshot.
local eq, ok = T.eq, T.ok
local D = "irmdev/x_app/sys_script_include/"

local function lines() return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n") end

-- create: name check, always a prompt, then the map entry
T.fresh()
T.file(D .. "Old.script.js")
vim.cmd.edit(T.root .. "/" .. D .. "Old.script.js")
vim.cmd("NowSync new sys_script_include MyNew")
local f = T.root .. "/" .. D .. "MyNew.script.js"
eq("new opens a local file", vim.fs.normalize(vim.api.nvim_buf_get_name(0)), f)
eq("new sends nothing", #T.calls(), 0)
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "var x;" })
T.rules({
  { match = "query sys_script_include", out = { records = vim.empty_dict() } },
  { match = "artifact create", out = { created = true, sys_id = T.ID2, record = { sys_id = T.ID2 } } },
})
vim.cmd("NowSync create")
ok("prompts even on dev", T.wait(function() return #T.prompts == 1 end))
T.settle(200)
eq("default is no", #T.calls("artifact create"), 0)
T.answers = { 2 }
vim.cmd("NowSync create")
ok("created", T.wait(function() return T.noted("Created sys_script_include") end))
local c = T.calls("artifact create")[1].line
ok("scope and instance are explicit", c:find("--scope x_app", 1, true) and c:find("--instance irmdev", 1, true))
eq("map keeps old and new", vim.json.decode(T.read(T.root .. "/" .. D .. "_map.json")), { Old = T.ID, MyNew = T.ID2 })
eq("nothing queued", require("nowsync.queue").get(f), nil)

-- create: an existing name stops before any write; uncertain outcomes don't touch the map
T.fresh()
f = T.file(D .. "Dup.script.js", "x", false)
vim.cmd.edit(f)
T.rules({ { match = "query", out = { records = { { sys_id = T.ID, name = "Dup" } } } } })
vim.cmd("NowSync create")
ok("duplicate reported", T.wait(function() return T.noted("already exists") end))
eq("no create", #T.calls("artifact"), 0)
T.rules({ { match = "query", out = { records = vim.empty_dict() } }, { match = "artifact", err = { code = "E_TIMEOUT", error = "t" } } })
T.answers = { 2 }
vim.cmd("NowSync create")
ok("timeout is not a failure", T.wait(function() return T.noted("not confirmed") end))
eq("one attempt", #T.calls("artifact"), 1)
eq("no map", T.read(T.root .. "/" .. D .. "_map.json"), nil)

-- background scripts
T.fresh()
vim.cmd.edit(T.file(D .. "A.script.js", "one\ntwo\nthree"))
vim.cmd("2,3NowSync bg")
f = vim.fs.normalize(vim.api.nvim_buf_get_name(0))
ok("goes to global/background", f:find("/irmdev/global/background/script%-%d+%-%d+%-%d+%.bg%.js$"))
ok("contains the selection only", lines():find("two\nthree", 1, true) and not lines():find("one", 1, true))
vim.cmd("silent write")
T.settle()
eq("saving does not push or run", #T.calls(), 0)
T.rules({ { match = "run", out = { executed = true, status = "failed", stdout = "hello", errors = { "Evaluator: x" } } } })
vim.cmd("NowSync run")
eq("run prompts on dev too", #T.prompts, 1)
eq("default is no", #T.calls("run"), 0)
T.answers = { 2 }
vim.cmd("NowSync run")
ok("output shown", T.wait(function() return lines():find("hello", 1, true) end))
ok("status failed is a failure", T.noted("failed") and lines():find("Evaluator: x", 1, true))
ok("script sent on stdin", T.calls("run")[1].stdin:find("two\nthree", 1, true))

T.fresh()
vim.cmd.edit(T.file("irmdev/x_app/background/s.bg.js", "gs.info(1)", false))
T.answers = { 2 }
vim.cmd("NowSync run")
T.settle()
ok("scoped script refused", T.noted("snu can only run scripts in global"))
eq("not run", #T.calls("run"), 0)

T.fresh()
vim.cmd.edit(T.file("irmdev/global/background/s.bg.js", "gs.info(1)", false))
T.rules({ { match = "run", err = { code = "E_TIMEOUT", error = "t" } } })
T.answers = { 2 }
vim.cmd("NowSync run")
ok("timeout says it may still run", T.wait(function() return lines():find("may still be running", 1, true) end))
T.settle(200)
eq("never rerun", #T.calls("run"), 1)
T.fresh()
vim.cmd.edit(T.file("irmdev/global/background/s.bg.js", "gs.info(1)", false))
T.rules({ { match = "run", err = { code = "E_DISABLED", error = "off", details = { source = "host", gate = "backgroundScripts" } } } })
T.answers = { 2 }
vim.cmd("NowSync run")
ok("explains the permission", T.wait(function() return T.noted("snu permissions set backgroundScripts on") end))
eq("does not change it", #T.calls("permissions"), 0)

-- load scope
T.fresh()
vim.cmd.edit(T.file(D .. "A.script.js"))
T.rules({ { match = "pull-scope", write = { [T.root .. "/" .. D .. "B.script.js"] = "b" }, out = {
  outcome = "partial", note = "some tables skipped", totals = { records = 1, filesWritten = 1 },
  tables = { { table = "sys_script_include", records = { { sys_id = T.ID2, name = "B", files = {
    { field = "script", path = D .. "B.script.js", action = "created" },
    { field = "description", path = D .. "B.description.txt", action = "skipped_empty" },
    { field = "x", path = "../../evil.js", action = "skipped_empty" } } } } } },
} } })
vim.cmd("NowSync scope!")
ok("partial is a warning with the note", T.wait(function() return T.noted("some tables skipped") end))
eq("empty file created", T.read(T.root .. "/" .. D .. "B.description.txt"), "")
eq("path outside the workspace ignored", vim.uv.fs_stat(T.root .. "/../../evil.js"), nil)
vim.cmd("NowSync tree")
ok("tree lists tables", lines():find("sys_script_include (2)", 1, true))
vim.api.nvim_win_set_cursor(0, { 3, 0 })
vim.api.nvim_feedkeys(vim.keycode("<CR>"), "x", false)
ok("tree expands", lines():find("▸ B", 1, true))

-- global is never pulled by name
T.fresh()
vim.cmd.edit(T.file("irmdev/global/sys_script_include/A.script.js"))
T.rules({
  { match = "record get", out = { record = { sys_scope = { value = T.ID2 } } } },
  { match = "query sys_scope", out = { records = { { sys_id = T.ID2, name = "My App" } } } },
  { match = "pull-scope", out = { outcome = "complete", tables = {}, totals = vim.empty_dict() } },
})
vim.cmd("NowSync scope")
ok("owning app is used", T.wait(function() return #T.calls("pull-scope") == 1 end))
ok("by sys_id", T.calls("pull-scope")[1].line:find("pull-scope " .. T.ID2, 1, true))

-- search opens a hit at its line, pulling only the field
T.fresh()
T.file(D .. "A.script.js")
T.rules({
  { match = "search", out = { results = { { tableName = "sys_script_include", rowCount = 1, hits = { { sysId = T.ID2, name = "B",
    matches = { { field = "script", lineMatches = { { lineNumber = 2, content = "needle", isMatch = true } } } } } } } } } },
  { match = "pull", write = { [T.root .. "/" .. D .. "B.script.js"] = "1\nneedle\n3" },
    out = { records = { { sys_id = T.ID2, files = { { field = "script", path = D .. "B.script.js", action = "created" } } } } } },
})
vim.cmd("NowSync search needle")
ok("results shown", T.wait(function() return lines():find("B.script:2", 1, true) end))
vim.fn.search("needle", "w")
vim.fn.search("B.script:2", "w")
vim.api.nvim_feedkeys(vim.keycode("<CR>"), "x", false)
ok("hit opened", T.wait(function() return vim.api.nvim_buf_get_name(0):match("B%.script%.js$") end))
eq("at the line", vim.api.nvim_win_get_cursor(0)[1], 2)

-- metadata and completion
T.fresh()
f = T.file(D .. "A.script.js", "var gr = new GlideRecord('inc');")
vim.cmd.edit(f)
T.rules({
  { match = "query sys_db_object", once = true, out = { more = true, records = { { name = "incident" }, { name = "incident_task" } } } },
  { match = "query sys_db_object", out = { more = false, records = { { name = "task" } } } },
  { match = "query sys_properties", out = { records = { { name = 'odd"name' } } } },
  { match = "schema incident", out = { { name = "number", label = "Number", type = "string" }, { name = "caller_id", type = "reference", reference = "sys_user" } } },
})
vim.cmd("NowSync metadata")
ok("loaded", T.wait(function() return T.noted("3 tables") end))
ok("pages by name", T.calls("query sys_db_object")[2].line:find("name>incident_task", 1, true))
ok("quotes are escaped", T.read(T.root .. "/irmdev/properties.d.ts"):find('"odd\\"name"', 1, true))
vim.api.nvim_win_set_cursor(0, { 1, #"var gr = new GlideRecord('inc" - 1 })
local md = require("nowsync.metadata")
eq("completion context", { md.target("new GlideRecord('inc") }, { "tables", "inc" })
eq("no completion elsewhere", md.target("var a = 'inc"), nil)
vim.b.nowsync_complete = "tables"
eq("table names", md.completefunc(0, "inc"), { "incident", "incident_task" })
vim.cmd("NowSync schema incident")
ok("schema view", T.wait(function() return lines():find("reference:sys_user", 1, true) end))

-- switch: production prompt
T.fresh()
vim.cmd.edit(T.file("irm/global/sys_script_include/A.script.js"))
T.rules({ { match = "query sys_update_set", out = { records = { { sys_id = T.ID2, name = "Set 1" } } } },
  { match = "switch", out = { switched = true } } })
T.picks = { "Set 1" }
vim.cmd("NowSync switch updateset")
T.wait(function() return #T.prompts == 2 end)
T.settle(200)
eq("no by default", #T.calls("switch"), 0)
T.picks = { "Set 1", "Yes" }
vim.cmd("NowSync switch updateset")
ok("switched after yes", T.wait(function() return T.noted("Now using") end))
ok("explicit instance", T.calls("switch")[1].line:find("switch updateset " .. T.ID2 .. " --no-reload --instance irm", 1, true))

-- screenshot always names a page
T.fresh()
vim.cmd.edit(T.file(D .. "A.script.js"))
T.rules({ { match = "screenshot", err = { code = "E_SCREENSHOT_PERMISSION", error = "x" } } })
vim.cmd("NowSync screenshot")
ok("permission explained", T.wait(function() return T.noted("SN Utils icon") end))
ok("has a url", T.calls("screenshot")[1].line:find("--url https://irmdev", 1, true))

-- rename moves files and map together
T.fresh()
f = T.file(D .. "A.script.js", "keep")
vim.cmd.edit(f)
vim.cmd("NowSync rename B")
eq("file moved", { T.read(f), T.read(T.root .. "/" .. D .. "B.script.js") }, { nil, "keep" })
eq("map moved", vim.json.decode(T.read(T.root .. "/" .. D .. "_map.json")), { B = T.ID })
eq("nothing sent", #T.calls(), 0)

-- status never stores a token
T.fresh()
T.file(D .. "A.script.js")
T.rules({ { match = "context", out = { serviceNowReady = true, instances = { { name = "irmdev", url = "https://dev.acme.com", g_ck = "secret" } } } } })
vim.cmd("NowSync status")
ok("settings written", T.wait(function() return T.read(T.root .. "/irmdev/_settings.json") ~= nil end))
eq("no token", T.read(T.root .. "/irmdev/_settings.json"):find("secret", 1, true), nil)

eq("outside a workspace use the default", T.calls("context")[1].args, { "context", "--json" })
vim.cmd.edit(T.file("irmuat/global/sys_script_include/A.script.js"))
vim.cmd("NowSync status")
ok("status requested again", T.wait(function() return #T.calls("context") == 2 end))
eq("show gates for the current file", T.calls("context")[2].args, { "context", "--json", "--instance", "irmuat" })

-- snippets are valid
T.fresh()
for name, body in pairs(require("nowsync.tools").JELLY) do
  vim.cmd("enew!")
  ok("snippet " .. name, (pcall(vim.snippet.expand, body)))
  vim.snippet.stop()
end

-- info view and command completion
T.fresh()
vim.cmd.edit(T.file(D .. "A.script.js"))
vim.cmd("NowSync info")
ok("info names the record", lines():find("sys_script_include/A.script", 1, true))
eq("subcommand completion", require("nowsync").complete("upd", "NowSync upd"), { "updateset", "updateset!" })
ok("argument completion", vim.tbl_contains(require("nowsync").complete("de", "NowSync sdk de"), "deploy"))
