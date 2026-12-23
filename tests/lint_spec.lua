local T = _G.T
T.fresh({ lint = { ["debug-log"] = false } })
local lint = require("nowsync.lint")
local parser = vim.treesitter.get_string_parser
local gr = "var tasks = new GlideRecord('task'); "
local id = "'" .. T.ID .. "'"

local function samples(mode)
  local function check(src, expected, tbl, field)
    local result = lint.check(src, { table = tbl or "sys_script", field = field or "script" })
    T.eq(mode .. " " .. src, vim.tbl_map(function(d) return d.code end, result), expected)
  end
  check("current /* here */ .update\n();", { "current-update" })
  check("current.update();", {}, "sys_script_include")
  check("obj.current.update(); current.updateMultiple(); current.update;", {})
  check(gr .. "tasks.addQuery('active', true); tasks.query(); var n = tasks.getRowCount();", { "row-count" })
  check(gr .. "tasks.query(); tasks.getRowCount(); while (tasks.next()) {}", {})
  check(gr .. "tasks.query(); tasks.next(); tasks.getRowCount();", {})
  check(gr .. "tasks.setLimit(2); tasks.query(); tasks.getRowCount();", {})
  check("other.query(); other.getRowCount();", {})
  check("var a = " .. id .. "; var b = \"" .. T.ID2:upper() .. "\";", { "sys-id", "sys-id" })
  check("var a = 'x" .. T.ID .. "'; var b = '" .. T.ID:sub(2) .. "';", {})
  check(gr .. "for (var i=0; i<9; i++) { if (i) tasks.query(); tasks.get(i); }", { "loop-query", "loop-query" })
  check("while (next()) { " .. gr .. "tasks.get(key); use(tasks.name); }", { "loop-query" })
  check(gr .. "while (ok) doSomething()\ntasks.get(key);", {})
  check(gr .. "do { tasks.query(); } while (ok);", { "loop-query" })
  check(gr .. "for (var k in keys) tasks.get(k); tasks.query();", { "loop-query" })
  check(gr .. "while (tasks.next()) { map.get(i); db.query(); } tasks.get(id);", {})
  check(gr .. "while (ok) { later(function() { tasks.get(x); }); }", {})
  check(gr .. "tasks = other; while (ok) { tasks.get(x); }", {})
  -- the same name in several functions, as in most script includes
  check("X.prototype = { a: function() { " .. gr .. "tasks.query(); return tasks.getRowCount(); }, b: function(k) { "
    .. gr .. "for (var i in k) { tasks.get(i); } }, c: function() { " .. gr .. "tasks.query(); tasks.next(); } };",
    { "row-count", "loop-query" })
  check(gr .. "function f() { return tasks.get(1); } tasks.query(); tasks.getRowCount();", {})
  check("function f() { " .. gr .. "tasks = other; while (ok) tasks.get(x); } function g() { while (ok) tasks.get(x); }", {})
  check("gs.log('a'); gs.print(x); console.log(y);", { "debug-log", "debug-log", "debug-log" })
  check("gs.info(x); obj.gs.log(x); console.warn(y); console.log; gs.log[0];", {})
  check(gr .. "ajax.getXMLWait();", { "client-sync", "client-sync" }, "sys_script_client")
  check("ajax.getXMLWait();", { "client-sync" }, "sp_widget", "client_script")
  check(gr .. "ajax.getXMLWait();", {}, "sp_widget")
  check("ajax.getXML(callback); new GlideRecordSecure('x');", {}, "sys_script_client")
  check([=[/* current.update();
  gs.print(x); */ // gs.log(1)
  var a = "escaped \" gs.log(1)";
  var b = `console.log()
  current.update()`;
  var re = /[a/b]\/gs.log(x)|current.update()/g;
  if (ok) /console.log(x)/.test(s);
  gs.print(1);]=], { "debug-log" })
  check("// " .. id .. "\n/* " .. id .. " */ var r = /" .. id .. "/;", {})
  check("gs.print(1); // nowsync-ignore", {})
  check("// nowsync-ignore debug-log\ngs.log(1); current.update();", { "current-update" })
  check("current.update(); // nowsync-ignore current-update", {})
  check("// nowsync-ignore\n\ngs.print(1);", { "debug-log" })
  check("var s = '// nowsync-ignore'; /* // nowsync-ignore */ gs.log(1);", { "debug-log" })
  check("var x = `test ${`gs.log(x) ${a}`}`; gs.print(1);", { "debug-log" })
  check("var broken = 'current.update();", {})
end

if pcall(parser, "", "javascript") then samples("treesitter") end
vim.treesitter.get_string_parser = function() error("missing parser") end
local ok, err = pcall(samples, "fallback")
vim.treesitter.get_string_parser = parser
assert(ok, err)

local function diagnostics(buf) return vim.diagnostic.get(buf, { namespace = lint.ns }) end
local function edit(rel, src)
  vim.cmd.edit(T.file(rel, src or "console.log(x); current.update(); " .. id, false))
  return vim.api.nvim_get_current_buf()
end
local buf = edit("dev/global/sys_script/X.script.js", "gs.log(1);\n  current.update();")
T.ok("initial check", T.wait(function() return #diagnostics(buf) == 1 end))
local d = diagnostics(buf)[1] or {}
T.eq("position and severity", { d.code, d.lnum, d.col, d.severity }, { "current-update", 1, 2, vim.diagnostic.severity.WARN })
local other = vim.api.nvim_create_namespace("other")
vim.diagnostic.set(other, buf, { { lnum = 0, col = 0, message = "other" } })
local function change(src)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { src })
  vim.api.nvim_exec_autocmds("TextChangedI", { buffer = buf })
end
change("current.update();")
change("var id = " .. id)
T.eq("debounced", (diagnostics(buf)[1] or {}).code, "current-update")
T.ok("latest text", T.wait(function() return (diagnostics(buf)[1] or {}).code == "sys-id" end))
change("current.update();")
vim.cmd("NowSync lint")
T.settle(300)
T.eq("toggle cancels pending work", diagnostics(buf), {})
T.eq("other namespace kept", #vim.diagnostic.get(buf, { namespace = other }), 1)
change("gs.log(1); current.update();")
vim.cmd("NowSync lint")
T.ok("toggle keeps rule settings", T.wait(function() return #diagnostics(buf) == 1 end))
vim.api.nvim_buf_set_name(buf, T.root .. "/outside.js")
T.eq("rename clears", diagnostics(buf), {})
vim.api.nvim_buf_delete(buf, { force = true })

T.write(T.root .. "/app/now.config.json", "{}")
local excluded = {}
for _, rel in ipairs({ "app/src/sys_script/X.script.js", "dev/global/sys_script/X.script.html",
  "dev/global/sp_widget/X/css.css", "dev/global/background/X.bg.js", "dev/global/background/output.js",
  "outside.js" }) do
  excluded[#excluded + 1] = edit(rel)
end
buf = edit("dev/global/sys_script_client/Y.script.js", "ajax.getXMLWait();")
T.ok("client buffer", T.wait(function() return #diagnostics(buf) == 1 end))
for _, b in ipairs(excluded) do T.eq("excluded " .. vim.api.nvim_buf_get_name(b), diagnostics(b), {}) end
change("gs.log(1);")
vim.cmd("bunload!")
T.settle(300)
T.eq("unload clears", diagnostics(buf), {})
T.eq("local only", T.calls(), {})

T.fresh({ lint = false })
buf = edit("dev/global/sys_script/X.script.js", "gs.print(x);")
T.settle(300)
T.eq("disabled", diagnostics(buf), {})
vim.cmd("NowSync lint")
T.ok("enable for session", T.wait(function() return #diagnostics(buf) == 1 end))
change("current.update();")
require("nowsync").teardown()
T.settle(300)
T.eq("teardown clears", diagnostics(buf), {})

T.fresh({ push_on_save = false })
local file = T.file("dev/global/sys_script/X.script.js", "current.update();")
vim.cmd.edit(file)
buf = vim.api.nvim_get_current_buf()
T.ok("default on", T.wait(function() return #diagnostics(buf) == 1 end))
change("current.update(); // edit")
vim.cmd("silent write")
T.ok("warning allows save", T.read(file):find("// edit", 1, true))
T.ok("save still queued", T.wait(function() return require("nowsync.queue").get(file) ~= nil end))
T.eq("save in queue mode stays local", T.calls(), {})
require("nowsync.queue").clear()
