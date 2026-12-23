-- XML payload reader, history, compare, update sets.
local eq, ok = T.eq, T.ok
T.fresh()
local xml = require("nowsync.xml")
local ID, ID2 = T.ID, T.ID2

local function payload(script, extra)
  return ('<?xml version="1.0" encoding="UTF-8"?><record_update table="sys_script_include"><sys_script_include action="INSERT_OR_UPDATE">'
    .. "<name>A</name><script>%s</script><sys_id>%s</sys_id>%s</sys_script_include></record_update>"):format(script, ID, extra or "")
end
local function field(p, f, id)
  local r, err = xml.record_fields(p, "sys_script_include", id or ID)
  return r and r[f], err
end

eq("cdata", field(payload("<![CDATA[if (a < b && c) {}]]>"), "script"), "if (a < b && c) {}")
eq("split cdata", field(payload("<![CDATA[x ]]]]><![CDATA[> y]]>"), "script"), "x ]]> y")
eq("entities", field(payload("a &lt; b &amp;&amp; c &#65;&#x42; &amp;lt;"), "script"), "a < b && c AB &lt;")
eq("tag-like text in cdata", field(payload("<![CDATA['</script><script>']]>"), "script"), "'</script><script>'")
eq("whitespace kept", field(payload("<![CDATA[\n  x\n\n]]>"), "script"), "\n  x\n\n")
eq("empty field", field(payload(""), "script"), "")
eq("self-closed field", field(payload("x", "<css/>"), "css"), "")
eq("quoted > in attribute", field(payload("x", '<d display_value="a > b">1</d>'), "d"), "1")
eq("nested elements are not text", field(payload("x", "<n><m/></n>"), "n"), false)
ok("other record", select(2, field(payload("x"), "script", ID2)):find("does not contain", 1, true))
ok("delete", select(2, xml.record_fields(payload("x"):gsub("INSERT_OR_UPDATE", "DELETE"), "sys_script_include", ID)):find("deleted", 1, true))
eq("broken xml", (xml.parse("<a><b></a>")), nil)
eq("doctype refused", (xml.parse('<!DOCTYPE a [<!ENTITY x "y">]><a>&x;</a>')), nil)

local function lines() return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n") end
local F = "irmdev/x_app/sys_script_include/A.script.js"
local E1, E2, V1 = ("1"):rep(32), ("2"):rep(32), ("3"):rep(32)
local function history_rules(extra)
  local rules = {
    { match = "--fields sys_update_name", out = { record = { sys_update_name = "sys_script_include_" .. ID } } },
    { match = "query sys_update_xml", out = { records = {
      { sys_id = E1, update_set = ID2, ["update_set.name"] = "Open set", ["update_set.state"] = "in progress", sys_updated_on = "2026-03-01 10:00:00" },
      { sys_id = E2, update_set = ID2, ["update_set.name"] = "Done set", ["update_set.state"] = "complete", sys_updated_on = "2026-02-01 10:00:00" },
    } } },
    { match = "query sys_update_version", out = { records = { { sys_id = V1, state = "current", sys_created_on = "2026-01-01 10:00:00" } } } },
    { match = "record get sys_update_xml " .. E1, out = { record = { payload = payload("open") } } },
    { match = "record get sys_update_xml " .. E2, out = { record = { payload = payload("done") } } },
    { match = "record get sys_update_version", out = { record = { payload = payload("mine") } } },
  }
  for i, r in ipairs(extra or {}) do table.insert(rules, i, r) end
  T.rules(rules)
end

-- recommended compare: the completed set wins over newer, open work
T.fresh()
local f = T.file(F, "mine")
vim.cmd.edit(f)
history_rules()
vim.cmd("NowSync compare")
ok("diff opens", T.wait(function() return vim.wo.diff end))
vim.cmd("wincmd h")
eq("baseline text", lines(), "done")
eq("baseline is read-only", vim.bo.modifiable, false)
vim.cmd("NowSync source")
ok("source opens the update set", T.opened[1]:find("sys_update_set.do?sys_id=" .. ID2, 1, true))
eq("no licence check for the recommended compare", #T.calls("context"), 0)
vim.cmd("silent! tabonly | silent! only")

-- one unreadable source still shows the other
T.fresh()
f = T.file(F, "mine")
vim.cmd.edit(f)
history_rules({ { match = "query sys_update_xml", err = { code = "E_ACL", error = "no read" } } })
vim.cmd("NowSync history")
ok("history shows", T.wait(function() return lines():find("2026-01-01", 1, true) end))
ok("with the reason for the rest", lines():find("Customer updates can't be read", 1, true))

-- choosing a baseline needs Pro
T.fresh()
f = T.file(F, "mine")
vim.cmd.edit(f)
history_rules({ { match = "context", out = { helper = { proFeatures = false } } } })
vim.cmd("NowSync history")
T.wait(function() return lines():find("Open set", 1, true) end)
ok("current version first", lines():find("Version.*Open set.*Done set"))
vim.fn.search("Open set", "w")
vim.api.nvim_feedkeys(vim.keycode("<CR>"), "x", false)
ok("free tier is told", T.wait(function() return T.noted("needs SN Utils Pro") end))
history_rules({ { match = "context", out = { helper = { proFeatures = true } } } })
vim.api.nvim_feedkeys(vim.keycode("<CR>"), "x", false)
ok("pro compares", T.wait(function() return vim.wo.diff end))
vim.cmd("wincmd h")
eq("chosen text", lines(), "open")
vim.cmd("silent! tabonly | silent! only")

-- compare two update sets
T.fresh()
vim.cmd.edit(T.file(F, "mine"))
T.rules({
  { match = "query sys_update_set", out = { records = { { sys_id = ID, name = "Set A" }, { sys_id = ID2, name = "Set B" } } } },
  { match = "update_set=" .. ID .. "^", out = { records = { { sys_id = E1, name = "sys_script_include_" .. ID, type = "Script Include", target_name = "A" },
    { sys_id = V1, name = "sys_script_" .. ID, type = "Business Rule", target_name = "OnlyA" } } } },
  { match = "update_set=" .. ID2 .. "^", out = { records = { { sys_id = E2, name = "sys_script_include_" .. ID, type = "Script Include", target_name = "A" } } } },
  { match = "context", out = { helper = { proFeatures = true } } },
  { match = "record get sys_update_xml " .. E1, out = { record = { payload = payload("left") } } },
  { match = "record get sys_update_xml " .. E2, out = { record = { payload = payload("right") } } },
})
T.picks = { "Set A", "Set B" }
vim.cmd("NowSync updateset!")
ok("grouped", T.wait(function() return lines():find("In both (1)", 1, true) and lines():find("Only in Set A (1)", 1, true) end))
vim.fn.search("Script Include", "w")
vim.api.nvim_feedkeys(vim.keycode("<CR>"), "x", false)
ok("diff of both", T.wait(function() return vim.wo.diff and #vim.api.nvim_tabpage_list_wins(0) == 2 end))
eq("right side", lines(), "right")
vim.cmd("silent! tabonly | silent! only")

T.fresh()
vim.cmd.edit(T.file(F, "mine"))
T.rules({
  { match = "query sys_update_set", out = { records = { { sys_id = ID2, name = "Set B" } } } },
  { match = "query sys_update_xml", out = { records = { { sys_id = E2, name = "sys_script_include_" .. ID, type = "Script Include", target_name = "A" } } } },
  { match = "context", out = { helper = { proFeatures = true } } },
  { match = "record get sys_update_xml", out = { record = { payload = payload("in set") } } },
})
T.picks = { "Set B" }
vim.cmd("NowSync updateset")
ok("marks local copies", T.wait(function() return lines():find("%* .*Script Include") end))
vim.fn.search("Script Include", "w")
vim.api.nvim_feedkeys(vim.keycode("<CR>"), "x", false)
ok("diff against the file", T.wait(function() return vim.wo.diff end))
vim.cmd("silent! tabonly | silent! only")

-- an update without the field is not a match
for _, case in ipairs({ { "<name>A</name>", "does not contain: script" }, { "<script>mine</script>", "files match this update" } }) do
  T.fresh()
  vim.cmd.edit(T.file(F, "mine"))
  T.rules({
    { match = "query sys_update_set", out = { records = { { sys_id = ID2, name = "Set B" } } } },
    { match = "query sys_update_xml", out = { records = { { sys_id = E2, name = "sys_script_include_" .. ID, type = "Script Include", target_name = "A" } } } },
    { match = "context", out = { helper = { proFeatures = true } } },
    { match = "record get sys_update_xml", out = { record = { payload = "<record_update><sys_script_include>" .. case[1]
      .. "<sys_id>" .. ID .. "</sys_id></sys_script_include></record_update>" } } },
  })
  T.picks = { "Set B" }
  vim.cmd("NowSync updateset")
  T.wait(function() return lines():find("%* .*Script Include") end)
  vim.fn.search("Script Include", "w")
  vim.api.nvim_feedkeys(vim.keycode("<CR>"), "x", false)
  ok(case[2], T.wait(function() return T.noted(case[2]) end))
  eq("one message", #T.notes, 1)
end

-- comparing never writes
for _, c in ipairs(T.calls()) do
  ok("read only: " .. c.args[1], vim.tbl_contains({ "query", "record", "context" }, c.args[1]) and c.args[2] ~= "update")
end
