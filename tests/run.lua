-- Headless tests: nvim -l tests/run.lua   (from the repo root)
vim.opt.rtp:prepend(vim.fn.getcwd())

local failures, count = 0, 0
local function eq(name, got, want)
  count = count + 1
  if not vim.deep_equal(got, want) then
    failures = failures + 1
    io.stderr:write(("FAIL %s\n  got:  %s\n  want: %s\n"):format(name, vim.inspect(got), vim.inspect(want)))
  end
end

local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp .. "/irmdev/global/sys_script_include", "p")
vim.fn.mkdir(tmp .. "/irmdev/x_app/sp_widget/My-Widget", "p")

require("nowsync.config").setup({ root = tmp, auto_start_bridge = false, open_on_push = false })
local path = require("nowsync.path")

local si = tmp .. "/irmdev/global/sys_script_include/MyUtils.script.js"
local info = path.parse(si)
eq("script include table", info and info.table, "sys_script_include")
eq("script include name", info and info.name, "MyUtils")
eq("script include field", info and info.field, "script")
eq("script include instance", info and info.instance, "irmdev")

local w = path.parse(tmp .. "/irmdev/x_app/sp_widget/My-Widget/client_script.js")
eq("widget name", w and w.name, "My-Widget")
eq("widget field", w and w.field, "client_script")
eq("widget scope", w and w.scope, "x_app")

eq("outside root", path.parse("/etc/passwd"), nil)
eq("map file ignored", path.parse(tmp .. "/irmdev/global/sys_script_include/_map.json"), nil)
eq("too shallow", path.parse(tmp .. "/irmdev/global/MyUtils.script.js"), nil)

local fd = assert(io.open(tmp .. "/irmdev/global/sys_script_include/_map.json", "w"))
fd:write('{"MyUtils": "0123456789abcdef0123456789abcdef"}')
fd:close()
eq("sys_id lookup", path.sys_id(info), "0123456789abcdef0123456789abcdef")

eq("dev is safe", path.is_safe_instance("irmdev"), true)
eq("uat is safe", path.is_safe_instance("acmeuat"), true)
eq("prod not safe", path.is_safe_instance("irm"), false)
require("nowsync.config").setup({ root = tmp, safe_instance_patterns = false })
eq("guard disabled", path.is_safe_instance("irm"), true)

vim.fn.delete(tmp, "rf")
print(("%d/%d passed"):format(count - failures, count))
os.exit(failures == 0 and 0 or 1)
