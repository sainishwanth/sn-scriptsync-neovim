-- Records, form, browser, applications, agent files, menu, client types, renames, domain, SDK check.
local eq, ok = T.eq, T.ok
local D = "irmdev/global/sys_script_include/"

local function lines() return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n") end
local function press(k) vim.api.nvim_feedkeys(vim.keycode(k), "xm", false) end
local function on(text)
  for i, l in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
    if l:find(text, 1, true) then return vim.api.nvim_win_set_cursor(0, { i, 0 }) end
  end
  error("no line with " .. text .. " in:\n" .. lines())
end
local function shows(text) return T.wait(function() return lines():find(text, 1, true) ~= nil end) end
local function put(data) vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(vim.json.encode(data), "\n")) end
local function open(inst)
  T.fresh()
  local f = T.file((inst or "irmdev") .. "/global/sys_script_include/A.script.js", "a")
  vim.cmd.edit(f)
  return f
end

-- query and record view
open()
T.rules({
  { match = "query incident", out = { records = { { sys_id = T.ID2, number = "INC1", short_description = "x\ny" } }, more = false } },
  { match = "record get incident", out = { record = { sys_id = T.ID2, number = "INC1", state = "2", caller_id = { value = "u1" } } } },
})
vim.cmd("NowSync query incident active=true^priority=1 fields=number,short_description limit=5")
ok("rows shown", shows("INC1  |  x ..."))
local c = T.calls("query incident")[1].args
eq("query arguments", c, { "query", "incident", "active=true^priority=1", "--fields", "sys_id,number,short_description",
  "--limit", "5", "--no-links", "--instance", "irmdev", "--json" })
on("INC1")
press("<CR>")
ok("record opens", shows("caller_id"))
ok("reference shows its value", lines():find("caller_id%s+u1"))

-- editing: only changed fields, asks even on dev
on("state")
press("e")
ok("editor holds the field", shows('"state": "2"'))
vim.cmd("silent write")
ok("no change sends nothing", T.wait(function() return T.noted("Nothing changed") end))
on("state")
press("e")
put({ state = "3" })
vim.cmd("silent write")
eq("edit asks on dev", #T.prompts, 1)
T.settle()
eq("edit default is No", #T.calls("record update-batch"), 0)
eq("text is kept", lines(), '{"state":"3"}')
T.answers = { 2 }
vim.cmd("silent write")
ok("edit sent", T.wait(function() return T.noted("Updated 1 field") end))
eq("payload", vim.json.decode(T.calls("record update-batch")[1].stdin), { state = "3" })
vim.cmd("enew")
vim.cmd("NowSync query incident -x")
T.settle()
eq("option-like query refused", #T.calls("query incident -x"), 0)

-- invalid JSON
open()
vim.cmd("NowSync record new incident")
ok("form opens", shows("short_description"))
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "{ nope" })
vim.cmd("silent write")
ok("bad JSON stays local", T.wait(function() return T.noted("Not valid JSON") end))

-- create with mandatory columns
open()
T.rules({
  { match = "schema task", out = { { name = "short_description", mandatory = true }, { name = "sys_id", mandatory = true },
    { name = "number", mandatory = true, readOnly = true }, { name = "note" } } },
  { match = "record create task", out = { sys_id = T.ID2, record = { sys_id = T.ID2 } } },
})
vim.cmd("NowSync record new task")
ok("mandatory columns only", shows("short_description") and not lines():find("number") and not lines():find("sys_id"))
put({ short_description = "hi", note = "" })
T.answers = { 2 }
vim.cmd("silent write")
ok("created", T.wait(function() return T.noted("Created task") end))
c = T.calls("record create task")[1].args
eq("empty values are left out", vim.json.decode(c[5]), { short_description = "hi" })
ok("and shown", shows("task " .. T.ID2))

-- delete: dry run, prompt, --confirm; the local map forgets the record
local f = open()
T.rules({ { match = "--dry-run", out = { dryRun = true, display = "A" } }, { match = "record delete", out = { deleted = true } } })
vim.cmd("NowSync record delete")
ok("delete asks on dev", T.wait(function() return #T.prompts == 1 end))
T.settle()
eq("delete default is No", #T.calls("--confirm"), 0)
T.answers = { 2 }
vim.cmd("NowSync record delete")
ok("deleted", T.wait(function() return T.noted("Deleted sys_script_include 'A'") end))
T.settle()
eq("map entry is gone", vim.json.decode(T.read(T.root .. "/" .. D .. "_map.json")).A, nil)
ok("file is kept", vim.uv.fs_stat(f))

-- batches
open()
T.rules({ { match = "--dry-run", out = { dryRun = true, table = "incident", mode = "create", rows = {} } },
  { match = "record create-many", out = { batchId = "b1", running = false,
    rows = { { index = 0, outcome = "succeeded" }, { index = 1, outcome = "succeeded" } } } },
  { match = "batch result", out = { batchId = "b1", running = false, rows = { { index = 0, outcome = "succeeded" } } } } })
vim.cmd("NowSync batch create incident")
shows("short_description")
put({ { short_description = "1" }, { short_description = "2" } })
vim.cmd("silent write")
ok("batch asks after the check", T.wait(function() return #T.prompts == 1 end))
T.settle()
eq("only the dry run ran", #T.calls("create-many"), 1)
T.answers = { 2 }
vim.cmd("silent write")
ok("outcomes shown", shows("create rows in incident: 2 succeeded"))
eq("rows on stdin", #vim.json.decode(T.calls("create-many")[3].stdin), 2)
vim.cmd("NowSync batch b1")
ok("batch result", shows("Batch b1: 1 succeeded"))
T.rules({ { match = "--dry-run", err = { code = "E_INVALID_PARAMS", error = "row 1 is wrong" } } })
vim.cmd("NowSync batch update incident")
ok("update rows need a sys_id", shows('"sys_id": ""'))
put({ { sys_id = T.ID, state = "3" } })
T.prompts, T.answers = {}, { 2 }
vim.cmd("silent write")
ok("a failed check is shown", T.wait(function() return T.noted("row 1 is wrong") end))
eq("and stops before the prompt", { #T.prompts, #T.calls("update-many") }, { 0, 1 })
T.rules({ { match = "--dry-run", out = { dryRun = true, table = "incident", mode = "update", rows = {} } },
  { match = "record update-many", out = { batchId = "b2", running = false, rows = { { index = 0, outcome = "succeeded" } } } } })
vim.cmd("silent write")
ok("rows updated", shows("update rows in incident: 1 succeeded"))
eq("update payload", vim.json.decode(T.calls("update-many")[3].stdin), { { sys_id = T.ID, state = "3" } })

-- attachments
f = open()
T.rules({ { match = "query sys_attachment", out = { records = { { sys_id = T.ID2, file_name = "n.txt", size_bytes = "3" } } } },
  { match = "--overwrite", out = { filePath = "/x/n.txt" } },
  { match = "attachment download", err = { code = "E_FILE_EXISTS", error = "exists" } } })
vim.cmd("NowSync attachments")
ok("attachment listed", shows("n.txt"))
on("n.txt")
press("<CR>")
ok("replace asks", T.wait(function() return #T.prompts == 1 end))
T.settle()
eq("not replaced by default", #T.calls("--overwrite"), 0)
T.answers = { 2 }
press("<CR>")
ok("downloaded", T.wait(function() return T.noted("Downloaded /x/n.txt") end))
press("D")
T.settle()
eq("attachment delete needs Yes", #T.calls("attachment delete"), 0)
vim.cmd.edit(f)
local outside = vim.fn.tempname()
T.write(outside, "x")
T.answers = { 2 }
vim.cmd("NowSync attach " .. outside)
ok("file outside the workspace refused", T.wait(function() return T.noted("can only attach files below") end))
vim.cmd("NowSync attach " .. f)
ok("uploaded", T.wait(function() return T.noted("Attached A.script.js") end))
eq("upload target", { unpack(T.calls("attachment upload")[1].args, 3, 4) }, { "sys_script_include", T.ID })
eq("downloaded files are not records", require("nowsync.path").parse(T.root .. "/irmdev/attachments/" .. T.ID .. "/a.min.js"), nil)

-- application, table, column
open()
vim.cmd("NowSync app new My App")
shows("x_vendor_my_app")
vim.cmd("silent write")
ok("placeholder prefix refused", T.wait(function() return T.noted("your vendor prefix") end))
put({ name = "My App", scope = "x_acme_my" })
T.answers = { 2 }
T.rules({ { match = "record create sys_app", out = { sys_id = T.ID2 } } })
vim.cmd("silent write")
ok("app created", T.wait(function() return T.noted("Created My App") end))

T.fresh()
vim.cmd.edit(T.file("irmdev/x_acme_my/sys_script/A.script.js"))
vim.cmd("NowSync table new thing")
shows("x_acme_my_thing")
put({ name = "x_acme_my_thing", label = "Thing", extends = "task" })
T.rules({ { match = "query sys_db_object", out = { records = { { sys_id = T.ID2, name = "task" } } } },
  { match = "record create", out = { sys_id = T.ID } }, { match = "--dry-run", out = {} } })
T.answers = { 2 }
vim.cmd("silent write")
ok("table created", T.wait(function() return T.noted("Created x_acme_my_thing") end))
c = T.calls("record create sys_db_object")[1].args
eq("parent by sys_id", vim.json.decode(c[5]).super_class, T.ID2)
eq("in the scope", { c[6], c[7] }, { "--scope", "x_acme_my" })
vim.cmd("NowSync table column x_acme_my_thing color choice")
shows("internal_type")
put({ element = "color", column_label = "Color", internal_type = "choice", choices = { "red", { value = "b", label = "Blue" } } })
T.answers = { 2, 2 }
vim.cmd("silent write")
ok("choices sent", T.wait(function() return #T.calls("record create-many sys_choice") == 1 end))
shows("Choices of color")
eq("choice rows", vim.json.decode(T.calls("create-many sys_choice")[1].stdin)[2].label, "Blue")

-- REST: GET runs, anything else asks
open()
T.rules({ { match = "rest /api/x", out = { hello = 1 } } })
vim.cmd("NowSync rest /api/x")
ok("GET result", shows('"hello": 1'))
eq("GET does not ask", #T.prompts, 0)
vim.cmd("NowSync rest DELETE /api/x")
T.settle()
eq("DELETE needs Yes", { #T.prompts, #T.calls("--method") }, { 1, 0 })
vim.cmd("NowSync analyze table x_app")
ok("analysis", T.wait(function() return #T.calls("type analyze table --scope x_app") == 1 end))
shows("How table records")

-- form in the browser
open()
local form = { success = true, table = "incident", sysId = T.ID2, isNewRecord = false,
  fields = { state = { value = "2", displayValue = "In Progress", mandatory = true } } }
T.rules({ { match = "browser form", out = form } })
vim.cmd("NowSync form")
ok("form fields", shows("In Progress (2)   *"))
ok("limited to the instance's tabs", T.calls("browser form")[1].line:find("--url https://irmdev.service-now.com/*", 1, true))
vim.cmd("NowSync form set state 3")
ok("set asks", T.wait(function() return #T.prompts == 1 end))
T.settle()
eq("set default is No", #T.calls("browser set"), 0)
T.answers = { 2, 2 }
vim.cmd("NowSync form set state 3")
ok("set", T.wait(function() return T.noted("not saved until") end))
vim.cmd("NowSync form action sysverb_update")
ok("button pressed", T.wait(function() return T.noted("Pressed sysverb_update") end))
T.rules({ { match = "browser form", err = { code = "E_NO_FORM", error = "x" } } })
vim.cmd("NowSync grab")
ok("no form", T.wait(function() return T.noted("No form is open") end))

T.fresh()
f = T.file(D .. "A.script.js")
vim.cmd("enew")
T.rules({ { match = "browser form", out = { success = true, table = "sys_script_include", sysId = T.ID, isNewRecord = false } } })
vim.cmd("NowSync grab")
ok("grab opens the local file", T.wait(function() return vim.fs.normalize(vim.api.nvim_buf_get_name(0)) == f end))

-- pages
vim.cmd("NowSync go incident.do?sys_id=-1")
ok("go", T.wait(function() return #T.calls("browser nav https://irmdev.service-now.com/incident.do?sys_id=-1") == 1 end))
vim.cmd("NowSync go https://irmdev.service-now.com.evil.example/")
ok("foreign address refused", T.wait(function() return T.noted("not on irmdev") end))
eq("one page opened", #T.calls("browser nav"), 1)

-- preview tab reloads after a push, without discarding unsaved forms
T.fresh({ conflict_check = false })
f = T.file("irmdev/global/sp_widget/W/script.js", "a")
T.write(T.root .. "/irmdev/global/sp_widget/W/_test_urls.txt", "/sp?id=a\n\nhttps://other.example/b\n")
vim.cmd.edit(f)
T.picks = { "other.example" }
vim.cmd("NowSync preview")
eq("preview opens the picked page", T.opened, { "https://other.example/b" })
T.picks = { "/sp?id=a" }
T.rules({ { match = "browser nav", out = { tabId = 7 } } })
vim.cmd("NowSync preview!")
ok("remembered", T.wait(function() return T.noted("reloads after each push") end))
vim.cmd("NowSync push")
ok("tab reloaded", T.wait(function() return #T.calls("--tab 7 --no-discard-unsaved") == 1 end))
local tpl = T.root .. "/irmdev/global/sp_widget/W/sp_ng_template/template^t^" .. T.ID2 .. ".html"
T.write(tpl, "<p/>")
require("nowsync.queue").sync({ tpl })
ok("a widget template reloads it too", T.wait(function() return #T.calls("--tab 7") == 2 end))
T.rules({ { match = "browser nav", err = { code = "E_NOT_FOUND", error = "x" } } })
vim.cmd("NowSync push")
ok("lost tab is forgotten", T.wait(function() return T.noted("could not be reloaded") end))
T.fresh()
vim.cmd.edit(T.file("irmdev/x_app/sys_ui_page/P/html.xml"))
T.rules({ { match = "record get sys_ui_page", out = { record = { name = "P" } } } })
vim.cmd("NowSync preview")
ok("UI page address", T.wait(function() return T.opened[1] == "https://irmdev.service-now.com/x_app_P.do" end))

T.opened = {}
vim.cmd.edit(T.file("irmdev/global/sp_page/Home.css.scss"))
T.rules({ { match = "record get sp_page", out = { record = { id = "my home" } } } })
vim.cmd("NowSync preview")
ok("portal page address", T.wait(function() return T.opened[1] == "https://irmdev.service-now.com/sp?id=my%20home" end))

-- switch domain
open()
T.rules({ { match = "query domain", out = { records = { { sys_id = T.ID2, name = "ACME" } } } } })
T.picks, T.answers = { "ACME" }, { 2 }
vim.cmd("NowSync switch domain")
ok("domain switched", T.wait(function() return #T.calls("switch domain " .. T.ID2) == 1 end))
T.wait(function() return T.noted("Now using domain") end)
open("irm")
T.rules({ { match = "query domain", out = { records = { { sys_id = T.ID2, name = "ACME" } } } } })
T.picks = { "ACME" }
vim.cmd("NowSync switch domain")
T.wait(function() return #T.prompts == 2 end)
T.settle()
eq("production needs Yes", { #T.prompts, #T.calls("switch domain") }, { 2, 0 })

-- schema with choices, search options
open()
T.rules({ { match = "schema incident", out = { { name = "state", type = "integer", choices = { { value = "1", label = "New" } } } } } })
vim.cmd("NowSync schema! incident")
ok("choices shown", shows("1 = New"))
eq("asked for choices", #T.calls("--choices"), 1)
vim.cmd("NowSync search foo bar tables=sys_script,sys_ui_page active")
ok("search options", T.wait(function() return #T.calls("search foo bar --limit 50 --tables sys_script,sys_ui_page --active-only") == 1 end))
shows("No matches")

-- create asks for mandatory columns; structure.json gives the suggestion
T.fresh()
f = T.file("irmdev/x_app/sys_script/BR.script.js", "x", false)
T.write(T.root .. "/irmdev/x_app/sys_script/structure.json", '{"columns":{"when":{"default":"before"}}}')
vim.cmd.edit(f)
T.rules({ { match = "query sys_script", out = { records = vim.empty_dict() } },
  { match = "schema sys_script", out = { { name = "collection", mandatory = true }, { name = "when", mandatory = true },
    { name = "name", mandatory = true }, { name = "script", mandatory = true } } },
  { match = "artifact create", out = { sys_id = T.ID2 } } })
local input, asked = vim.ui.input, {}
vim.ui.input = function(o, cb)
  table.insert(asked, { o.prompt, o.default })
  input(o, cb)
end
vim.cmd("NowSync create")
ok("cancelled input stops", T.wait(function() return T.noted("Not created") end))
eq("nothing sent", #T.calls("artifact"), 0)
asked, T.inputs, T.answers = {}, { "incident", "before" }, { 2 }
local real, body = require("nowsync.util").snu, nil
require("nowsync.util").snu = function(args, ...)
  if args[1] == "artifact" then body = require("nowsync.util").read_json(args[6]) end
  return real(args, ...)
end
vim.cmd("NowSync create")
ok("created with them", T.wait(function() return T.noted("Created sys_script") end))
eq("asked with suggestions", asked, { { "collection (mandatory): " }, { "when (mandatory): ", "before" } })
eq("body", body, { script = "x", collection = "incident", when = "before" })
vim.ui.input = input

-- renamed on the instance
local function renamed()
  T.fresh()
  local file = T.file(D .. "Old.script.js", "a")
  T.rules({ { match = "pull sys_script_include", write = { [file] = "b" }, out = { records = { { sys_id = T.ID, name = "New Name",
    files = { { path = D .. "Old.script.js", action = "updated" } } } } } } })
  return file
end
f = renamed()
vim.cmd("NowSync pull sys_script_include")
ok("rename offered", T.wait(function() return #T.prompts == 1 end))
T.settle()
ok("kept by default", vim.uv.fs_stat(f))
vim.cmd("NowSync pull sys_script_include")
T.wait(function() return #T.calls("pull") == 2 end)
T.settle()
eq("asked once per session", #T.prompts, 1)
renamed()
T.answers = { 2 }
vim.cmd("NowSync pull sys_script_include")
ok("renamed", T.wait(function() return vim.uv.fs_stat(T.root .. "/" .. D .. "NewName.script.js") ~= nil end))
eq("map follows", vim.json.decode(T.read(T.root .. "/" .. D .. "_map.json")), { NewName = T.ID })
T.settle()
-- a suffix snu adds when two records share a name is not a rename
T.fresh()
f = T.file(D .. "Dup-AAAA.script.js", "a")
T.rules({ { match = "pull", out = { records = { { sys_id = T.ID, name = "Dup", files = { { path = D .. "Dup-AAAA.script.js", action = "updated" } } } } } } })
vim.cmd("NowSync pull sys_script_include")
T.wait(function() return T.noted("Pulled") end)
T.settle()
eq("collision suffix is not a rename", #T.prompts, 0)

-- agent files: only on request or by option, only inside the markers
T.fresh()
vim.cmd("NowSync agent")
ok("copied", vim.fn.getreg('"'):find("snu discover", 1, true))
vim.cmd("NowSync agent install")
local agents = T.root .. "/AGENTS.md"
ok("AGENTS.md created", T.read(agents):find("nowsync:begin", 1, true))
T.write(agents, "# Mine\n\n<!-- nowsync:begin -->\nold\n<!-- nowsync:end -->\nafter\n")
T.write(T.root .. "/CLAUDE.md", "broken <!-- nowsync:begin -->\n")
vim.cmd("NowSync agent install")
local text = T.read(agents)
ok("own text is kept", text:find("^# Mine\n\n") and text:find("\nafter\n$") and not text:find("\nold\n"))
eq("damaged markers are left alone", T.read(T.root .. "/CLAUDE.md"), "broken <!-- nowsync:begin -->\n")
local root = T.root
T.write(agents, "keep\n")
require("nowsync").setup({ root = root, auto_start_bridge = false, open_on_push = false, monitor_external = false, log_file = T.log })
T.settle(50)
eq("off by default", T.read(agents), "keep\n")
require("nowsync").setup({ root = root, auto_start_bridge = false, open_on_push = false, monitor_external = false, log_file = T.log,
  agent_instructions = true })
ok("option updates existing files", T.wait(function() return T.read(agents):find("nowsync:begin", 1, true) end))

-- right-click menu
open()
vim.api.nvim_exec_autocmds("MenuPopup", { pattern = "n" })
local function entries() return vim.fn.menu_info("PopUp.NowSync").submenus or {} end
ok("entries for a synced file", vim.tbl_contains(entries(), "Push"))
ok("run is for background files", not vim.tbl_contains(entries(), "Run background script"))
vim.cmd("enew")
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "word" }) -- Neovim's own handler needs one under the cursor
vim.api.nvim_exec_autocmds("MenuPopup", { pattern = "n" })
eq("none elsewhere", entries(), {})
for _, e in ipairs(require("nowsync.menu").commands()) do
  local sub, arg = e:match("^(%S+)%s*(.*)$")
  ok("menu command " .. e, vim.tbl_contains(require("nowsync").complete("", "NowSync "), sub)
    and (arg == "" or vim.tbl_contains(require("nowsync").complete("", "NowSync " .. sub .. " "), arg)))
end
T.fresh({ context_menu = false })
vim.cmd.edit(T.file(D .. "A.script.js"))
vim.api.nvim_exec_autocmds("MenuPopup", { pattern = "n" })
eq("option turns it off", entries(), {})

-- types
T.fresh()
T.write(T.root .. "/node_modules/@servicenow/glide/src/types/GlideRecord.d.ts", "export declare class GlideRecord {\n}\n")
require("nowsync.types").generate()
ok("client typings are copied", (T.read(T.root .. "/nowsync-client.d.ts") or ""):find("interface NowSyncForm", 1, true))
local globals = T.read(T.root .. "/servicenow-globals.d.ts")
ok("and referenced", globals:find('<reference path="./nowsync-client.d.ts"', 1, true) and not globals:find("g_form: any", 1, true))

-- SDK: changes on the instance since the last deploy, and one record against the build
T.fresh()
local p = T.root .. "/apps/demo"
T.write(p .. "/now.config.json", '{"scope":"x_demo","name":"Demo"}')
T.write(p .. "/.snu/deploy.json", '{"instance":"irmdev"}')
T.write(p .. "/src/x.now.ts", "Record({ $id: Now.ID['my-rule'] })")
T.write(p .. "/src/keys.ts", ("'my-rule': { table: 'sys_script', id: '%s' }"):format(T.ID))
T.write(p .. "/dist/app/update/sys_script_" .. T.ID .. ".xml", ("<record_update><sys_script><sys_id>%s</sys_id><name>R</name>"
  .. "<script>built</script><sys_updated_on>1</sys_updated_on></sys_script></record_update>"):format(T.ID))
vim.cmd.edit(p .. "/src/x.now.ts")
vim.cmd("NowSync sdk check")
ok("needs a deploy to compare with", T.wait(function() return T.noted("never deployed") end))
T.write(p .. "/.snu/deployed.json", '{"instance":"irmdev","deployedAt":"2026-01-02T10:00:00Z"}')
T.rules({ { match = "query sys_metadata", out = { records = {
    { sys_id = T.ID, sys_class_name = "sys_script", sys_name = "Newer", sys_updated_on = "2026-01-02 10:00:05", sys_updated_by = "eve" },
    { sys_id = T.ID2, sys_class_name = "sys_script", sys_name = "Older", sys_updated_on = "2026-01-02 09:59:00", sys_updated_by = "me" } } } },
  { match = "record get sys_script", out = { record = { name = "R", script = "changed there" } } } })
vim.cmd("NowSync sdk check")
ok("newer record listed", shows("Newer"))
ok("older one is not", not lines():find("Older", 1, true))
on("Newer")
press("c")
ok("only the differing field", shows("  script") and not lines():find("\n%s*name"))
on("  script")
press("<CR>")
ok("diff of the field", T.wait(function() return vim.wo.diff end))
vim.cmd("tabonly | only")
vim.cmd.edit(p .. "/src/x.now.ts")
vim.cmd("NowSync sdk check")
shows("Newer")
on("Newer")
press("d")
ok("d hides this version", not lines():find("Newer", 1, true))
vim.cmd("NowSync sdk check")
T.settle()
ok("stays hidden", not lines():find("Newer", 1, true))
vim.cmd.edit(p .. "/src/x.now.ts")
vim.cmd("NowSync sdk compare")
ok("compare from the source line", shows("sys_script R"))
eq("check and compare only read", vim.tbl_filter(function(c)
  return c.args[1] ~= "query" and not vim.startswith(c.line, "record get ")
end, T.calls()), {})
ok("and both did read", #T.calls("query sys_metadata") > 0 and #T.calls("record get ") > 0)
