-- Record, batch and form writes: what is sent, what a prompt names, and what is left after a failure.
-- The replies have the shape of snu's own (server/dispatcher.ts, bulkCommands.ts, bulkWrite.ts).
local eq, ok = T.eq, T.ok
local BATCH = "bat_lzx1y2_a1b2c3d4"

local function lines(b) return table.concat(vim.api.nvim_buf_get_lines(b or 0, 0, -1, false), "\n") end
local function shows(text) return T.wait(function() return lines():find(text, 1, true) ~= nil end) end
local function press(k) vim.api.nvim_feedkeys(vim.keycode(k), "xm", false) end
local function on(text)
  for i, l in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
    if l:find(text, 1, true) then return vim.api.nvim_win_set_cursor(0, { i, 0 }) end
  end
  error("no line with " .. text .. " in:\n" .. lines())
end
local function put(data) vim.api.nvim_buf_set_lines(0, 0, -1, false, { vim.json.encode(data) }) end
local function save() vim.cmd("silent write") end
local function last_prompt() return T.prompts[#T.prompts] or "" end
local function fail(code, text, details)
  return { status = "error", code = code, error = text, status_code = 200, details = details or vim.NIL }
end

--- Go to the JSON buffer that is still open; nil when there is none.
local function form_buf()
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    local b = vim.api.nvim_win_get_buf(w)
    if vim.api.nvim_buf_get_name(b):find("nowsync://form/", 1, true) then
      vim.api.nvim_set_current_win(w)
      return b
    end
  end
end

local function open(rel)
  T.fresh()
  local f = T.file(rel or "irmdev/global/sys_script_include/A.script.js", "a")
  vim.cmd.edit(f)
  return f
end

--- One prompt, answered with the default, sends nothing and keeps the text.
local function default_is_no(name, call)
  T.prompts, T.answers = {}, {}
  save()
  ok(name .. " asks on dev", T.wait(function() return #T.prompts == 1 end))
  T.settle()
  eq(name .. " default is No", #T.calls(call), 0)
  ok(name .. " text is kept", form_buf())
end

-- record view: read again after a save, warnings passed on ----------------------------------------------
local function state(v)
  return { match = "record get incident", out = { table = "incident", sys_id = T.ID2, record = { sys_id = T.ID2, state = v } } }
end
open()
T.rules({ state("3") })
vim.cmd("NowSync record incident " .. T.ID2)
shows("state")
local view = vim.api.nvim_get_current_buf()
on("state")
press("e")
put({ state = "4" })
T.answers = { 2 }
T.rules({ state("4"), { match = "record update-batch", out = { success = true, awaited = true, table = "incident", sys_id = T.ID2,
  fields = { "state" }, persisted = { state = "4" }, warnings = { "Field 'note' did not persist (came back empty)" } } } })
save()
ok("snu's warnings are shown", T.wait(function() return T.noted("'note' did not persist") end))
ok("the view shows the saved value", T.wait(function() return lines(view):find("state%s+4") ~= nil end))

-- create ------------------------------------------------------------------------------------------------
open()
T.rules({
  { match = "schema task", out = { { name = "opened_by", mandatory = true, defaultValue = "javascript:gs.getUserID()" },
    { name = "state", mandatory = true, defaultValue = "1" } } },
  { match = "record create task", err = fail("E_TIMEOUT", "Timed out") },
})
vim.cmd("NowSync record new task")
ok("a plain default is filled in", shows('"state": "1"'))
ok("a script default is not", lines():find('"opened_by": ""', 1, true))
default_is_no("record new", "record create")
ok("no warning before anything was sent", not last_prompt():find("may already exist", 1, true))
T.answers = { 2 }
save()
ok("no answer is not a failure", T.wait(function() return T.noted("not confirmed") end))
default_is_no("second attempt", "record create x")
ok("second prompt says it may exist", last_prompt():find("may already exist", 1, true))
eq("sent once", #T.calls("record create task"), 1)

T.fresh()
vim.cmd.edit(T.file("irmdev/x_app/sys_script/BR.script.js", "x", false))
T.write(T.root .. "/irmdev/x_app/sys_script/structure.json", '{"columns":{"when":{"default":" JavaScript:x()"}}}')
T.rules({ { match = "query sys_script", out = { records = vim.empty_dict() } },
  { match = "schema sys_script", out = { { name = "when", mandatory = true, defaultValue = "javascript:y()" } } } })
local input, suggested = vim.ui.input, nil
vim.ui.input = function(o, cb)
  suggested = { o.prompt, o.default }
  cb(nil)
end
vim.cmd("NowSync create")
T.wait(function() return suggested end)
eq("script defaults are not suggested", suggested, { "when (mandatory): " })
vim.ui.input = input

-- attach, application, table, column ----------------------------------------------------------------------
local f = open()
vim.cmd("NowSync attach " .. f)
T.settle()
eq("attach default is No", { #T.prompts, #T.calls("attachment upload") }, { 1, 0 })
T.rules({ { match = "attachment upload", err = fail("E_TIMEOUT", "Timed out") } })
T.answers = { 2 }
vim.cmd("NowSync attach " .. f)
ok("upload not confirmed", T.wait(function() return T.noted("not confirmed") end))
vim.cmd("NowSync attach " .. f)
ok("the next attach says so", T.wait(function() return last_prompt():find("may already exist", 1, true) end))

open()
vim.cmd("NowSync app new My App")
shows("x_vendor_my_app")
put({ name = "My App", scope = "x_acme_my" })
default_is_no("app new", "record create")

open("irmdev/x_acme_my/sys_script/A.script.js")
vim.cmd("NowSync table new thing")
shows("x_acme_my_thing")
put({ name = "x_acme_my_thing", label = "Thing" })
default_is_no("table new", "record create")
put({ name = "x_acme_my_thing", label = "Thing", extends = "task" })
T.rules({ { match = "query sys_db_object", err = fail("E_ACL", "no") } })
for i = 1, 2 do -- the failed lookup must not lock the form
  T.notes = {}
  save()
  ok("parent lookup fails " .. i, T.wait(function() return T.noted("Looking up task failed") end))
end

-- batches: one entry per row in `rows`; anything but full success exits non-zero with them in `details` ---
local function report(rows, more)
  for i, r in ipairs(rows) do r.index = i - 1 end
  return vim.tbl_extend("force", { batchId = BATCH, table = "incident", mode = "create", running = false, rows = rows }, more or {})
end
local function row(n) return { short_description = n } end
local DRY = { match = "--dry-run", out = { dryRun = true, message = "Valid", table = "incident", mode = "create", rows = {} } }
local PARTIAL = fail("E_PARTIAL_FAILURE", "Batch partly written", report({
  { outcome = "succeeded", sys_id = T.ID }, { outcome = "failed", status = 403, error = "ACL" },
  { outcome = "unknown" }, { outcome = "not_attempted" } }))
local function batch(answer)
  open()
  T.rules({ DRY, answer })
  vim.cmd("NowSync batch create incident")
  shows("short_description")
end
local function sent()
  return vim.tbl_filter(function(c) return not c.line:find("--dry-run", 1, true) end, T.calls("create-many"))
end

batch({ match = "record create-many", err = PARTIAL })
put({ row("1"), row("2"), row("3"), row("4") })
T.answers = { 2 }
save()
ok("every outcome is shown", shows("1 failed, 1 not attempted, 1 succeeded, 1 unknown"))
ok("with the text of the unknown row", lines():find('"short_description": "3"', 1, true))
ok("the form stays for the rest", form_buf())
eq("only rows that were surely not written are left", vim.json.decode(lines()), { row("2"), row("4") })
T.rules({ DRY, { match = "record create-many", out = report({ { outcome = "succeeded" }, { outcome = "succeeded" } }) } })
T.answers = { 2 }
save()
ok("the rest is written", shows("2 succeeded"))
eq("written rows are not sent twice", vim.json.decode(sent()[2].stdin), { row("2"), row("4") })
ok("these rows can't exist yet", not last_prompt():find("may already exist", 1, true))
eq("form closes", form_buf(), nil)

batch({ match = "record create-many", err = fail("E_TIMEOUT", "No row is confirmed written", report({ { outcome = "unknown" } })) })
put({ row("1") })
T.answers = { 2 }
save()
ok("unknown row is reported", shows("1 unknown"))
eq("and can't be sent again", form_buf(), nil)

batch({ match = "record create-many", err = fail("E_TIMEOUT", "No answer for batch", { batchId = BATCH, cause = "E_TIMEOUT", retrySafe = false }) })
put({ row("1") })
T.answers = { 2 }
save()
ok("a lost answer points at the batch", T.wait(function() return T.noted(":NowSync batch " .. BATCH) end))
ok("the form is kept", form_buf())
save()
T.wait(function() return #T.prompts == 2 end)
ok("the next prompt says it may exist", last_prompt():find("may already exist", 1, true))
T.settle()
eq("nothing is sent by default", #sent(), 1)

open()
T.rules({ { match = "batch result", err = PARTIAL } })
vim.cmd("NowSync batch " .. BATCH)
ok("a partial batch can be looked up", shows("Batch " .. BATCH .. ": 1 failed, 1 not attempted, 1 succeeded, 1 unknown"))
T.rules({ { match = "batch result", out = report({ { outcome = "succeeded" }, { outcome = "unknown" } }, { running = true }) } })
vim.cmd("NowSync batch " .. BATCH)
ok("a running one says so", shows("still running"))
T.rules({ { match = "batch result", err = fail("E_NOT_FOUND", "no such batch") } })
vim.cmd("NowSync batch " .. BATCH)
ok("an unknown id is an error", T.wait(function() return T.noted("no such batch") end))

-- column; a choice that failed stays available
open("irmdev/x_acme_my/sys_script/A.script.js")
vim.cmd("NowSync table column x_acme_my_thing color choice")
shows("internal_type")
put({ element = "color", internal_type = "choice", choices = { "red", "blue" } })
default_is_no("table column", "record create")
T.rules({ { match = "record create-many", err = fail("E_PARTIAL_FAILURE", "Batch partly written",
  report({ { outcome = "succeeded" }, { outcome = "failed", error = "x" } }, { table = "sys_choice" })) },
  { match = "record create", out = { created = true, table = "sys_dictionary", sys_id = T.ID, name = "", record = { sys_id = T.ID } } } })
T.answers = { 2, 2 }
save()
ok("choice outcomes are shown", shows("Choices of color: 1 failed, 1 succeeded"))
ok("a form holds the rest", form_buf())
eq("only the failed choice", vim.tbl_map(function(r) return r.value end, vim.json.decode(lines())), { "blue" })

-- the form in the browser: the bridge passes on the helper's own reply, with `sysId` ----------------------
local form = { success = true, table = "incident", sysId = T.ID2, isNewRecord = false, tabId = 42,
  fields = { number = { value = "INC1", displayValue = "INC1" } } }
open()
T.rules({ { match = "browser form", out = form } })
for _, c in ipairs({ { "set state 3", "browser set" }, { "action sysverb_update", "browser action" } }) do
  T.prompts, T.answers = {}, {}
  vim.cmd("NowSync form " .. c[1])
  ok(c[2] .. " asks", T.wait(function() return #T.prompts == 1 end))
  ok(c[2] .. " names the record", last_prompt():find("incident INC1 (" .. T.ID2 .. ")", 1, true))
  T.settle()
  eq(c[2] .. " default is No", #T.calls(c[2]), 0)
  T.answers = { 2 }
  vim.cmd("NowSync form " .. c[1])
  ok(c[2] .. " goes to the tab that was read", T.wait(function() return #T.calls(c[2]) == 1 and T.calls(c[2])[1].line:find("--tab 42", 1, true) end))
end
ok("dialogs are left to the user", T.calls("browser action")[1].line:find("--no-suppress-dialogs", 1, true))

form.tabId, form.isNewRecord, form.sysId = nil, true, "-1"
T.rules({ { match = "browser form", out = form } })
T.answers = { 2 }
vim.cmd("NowSync form action sysverb_insert")
ok("works without a tab id", T.wait(function() return #T.calls("sysverb_insert") == 1 end))
ok("a new record is named as such", last_prompt():find("new incident", 1, true))
local call = T.calls("sysverb_insert")[1].line
ok("limited to the instance", call:find("--url https://irmdev.service-now.com/*", 1, true) and not call:find("--tab", 1, true))
T.rules({ { match = "browser form", out = { success = true, fields = vim.empty_dict() } } })
T.prompts = {}
vim.cmd("NowSync form action delete")
ok("an unnamed form is refused", T.wait(function() return T.noted("which record") end))
eq("without a prompt", #T.prompts, 0)

-- preview! only drives the tab to pages of the instance
T.fresh()
vim.cmd.edit(T.file("irmdev/global/sp_widget/W/script.js", "a"))
T.write(T.root .. "/irmdev/global/sp_widget/W/_test_urls.txt", "https://irmdev.service-now.com.evil.example/b\n")
vim.cmd("NowSync preview!")
ok("foreign page refused", T.wait(function() return T.noted("not on irmdev") end))
eq("nothing loaded", #T.calls("browser nav"), 0)

-- a class name from the instance goes into a path and a command line
T.fresh()
local project = T.root .. "/apps/demo"
T.write(project .. "/now.config.json", '{"scope":"x_demo","name":"Demo"}')
T.write(project .. "/.snu/deploy.json", '{"instance":"irmdev"}')
T.write(project .. "/.snu/deployed.json", '{"instance":"irmdev","deployedAt":"2026-01-02T10:00:00Z"}')
T.write(project .. "/src/x.now.ts", "x")
T.rules({ { match = "query sys_metadata", out = { records = {
  { sys_id = T.ID, sys_class_name = "--file", sys_name = "Odd", sys_updated_on = "2026-01-03 10:00:05", sys_updated_by = "eve" } } } } })
T.write(project .. "/dist/app/update/--file_" .. T.ID .. ".xml",
  ("<record_update><sys_script><sys_id>%s</sys_id><name>R</name></sys_script></record_update>"):format(T.ID))
vim.cmd.edit(project .. "/src/x.now.ts")
vim.cmd("NowSync sdk check")
shows("Odd")
for _, k in ipairs({ "<CR>", "c" }) do
  T.notes = {}
  on("Odd")
  press(k)
  ok("odd class refused by " .. k, T.wait(function() return T.noted("Not a table name") end, 1000))
end
T.settle()
eq("nothing read or opened", { #T.calls("record get"), #T.opened }, { 0, 0 })
