-- Path mapping and instance safety.
local eq = T.eq
T.fresh()
local path = require("nowsync.path")
local r = T.root

local info = path.parse(r .. "/irmdev/global/sys_script_include/MyUtils.script.js")
eq("script include table", info and info.table, "sys_script_include")
eq("script include name", info and info.name, "MyUtils")
eq("script include field", info and info.field, "script")
eq("script include instance", info and info.instance, "irmdev")

local w = path.parse(r .. "/irmdev/x_app/sp_widget/My-Widget/client_script.js")
eq("widget name", w and w.name, "My-Widget")
eq("widget field", w and w.field, "client_script")
eq("widget scope", w and w.scope, "x_app")

eq("outside root", path.parse("/etc/passwd"), nil)
eq("too shallow", path.parse(r .. "/irmdev/global/MyUtils.script.js"), nil)

-- files that are not records
for _, rel in ipairs({
  "irmdev/global/sys_script_include/_map.json",
  "irmdev/x_app/sp_widget/My-Widget/_test_urls.txt",
  "irmdev/x_app/sp_widget/My-Widget/_widget.json",
  "irmdev/x_app/sp_widget/My-Widget/.hidden.js",
  "irmdev/global/background/script-1.bg.js",
  "irmdev/global/flow_action_scripts/Act.script.js",
  "irmdev/agent/requests/a.b.json",
  "node_modules/a/b/x.d.ts",
  "irmdev/../sys_script_include/x.script.js",
}) do
  eq("not a record: " .. rel, path.parse(r .. "/" .. rel), nil)
end

-- widget templates belong to sp_ng_template
local tpl = path.parse(r .. "/irmdev/x_app/sp_widget/W/sp_ng_template/template^row.html^" .. T.ID .. ".html")
eq("ng-template table", tpl and tpl.table, "sp_ng_template")
eq("ng-template field", tpl and tpl.field, "template")
eq("ng-template id", tpl and path.sys_id(tpl), T.ID)

-- SDK sources never parse; field files below a now.config.json with a _map.json still do
T.write(r .. "/app/now.config.json", "{}")
T.write(r .. "/app/src/fluent/x.now.ts", "")
eq("sdk source is not a record", path.parse(r .. "/app/src/fluent/x.now.ts"), nil)
T.write(r .. "/now2/now.config.json", "{}")
T.write(r .. "/now2/global/sys_script_include/_map.json", "{}")
T.ok("mapped field file below an sdk project", path.parse(r .. "/now2/global/sys_script_include/A.script.js"))

local f = T.file("irmdev/global/sys_script_include/MyUtils.script.js")
eq("sys_id lookup", path.sys_id(path.parse(f)), T.ID)
T.write(r .. "/irmdev/global/sys_script_include/_map.json", '{"MyUtils":"--force"}')
eq("sys_id that looks like an option is refused", path.sys_id(path.parse(f)), nil)

eq("dev is safe", path.is_safe_instance("irmdev"), true)
eq("uat is safe", path.is_safe_instance("acmeuat"), true)
eq("prod not safe", path.is_safe_instance("irm"), false)
require("nowsync.config").setup({ root = r, safe_instance_patterns = false })
eq("guard disabled", path.is_safe_instance("irm"), true)
