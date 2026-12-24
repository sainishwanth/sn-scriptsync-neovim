-- NOW SDK apps.
local eq, ok = T.eq, T.ok

local function lines() return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n") end

--- A project below the workspace. The stub bridge reports this process, whose cwd is the repository, so
--- the folder check is stubbed to the workspace.
local function project(link)
  T.fresh()
  local p = T.root .. "/apps/demo"
  T.write(p .. "/now.config.json", '{"scope":"x_demo","name":"Demo"}')
  T.write(p .. "/package.json", '{"version":"1.0.0"}')
  T.write(p .. "/node_modules/@servicenow/sdk/package.json", '{"version":"4.2.0"}')
  T.write(p .. "/.snu/deploy.json", vim.json.encode({ instance = link or "irmdev" }))
  T.write(p .. "/src/x.now.ts", "Record({ $id: Now.ID['my-rule'] })")
  require("nowsync.bridge").bridge_cwd = function() return T.root end
  vim.cmd.edit(p .. "/src/x.now.ts")
  return p
end
local STATUS = { match = "status --json", out = { running = true, pid = 1, hostKind = "standalone" } }

-- saving a source never pushes and says so once
local p = project()
vim.cmd("silent write")
vim.cmd("silent write")
T.settle()
eq("no push", #T.calls(), 0)
eq("told once", #vim.tbl_filter(function(n) return n.msg:find("not synced on save", 1, true) end, T.notes), 1)

-- deploy
T.rules({ STATUS, { match = "sdk deploy", delay = 300, out = { installed = true, partial = true, instanceChecked = false,
  app = { version = "1.0.0" }, flowActivation = { total = 2, failed = 1 } } } })
vim.cmd("NowSync sdk deploy")
T.wait(function() return T.noted("Building") end)
vim.cmd("NowSync sdk deploy")
ok("second deploy refused", T.wait(function() return T.noted("still running") end))
ok("partial is a warning", T.wait(function()
  for _, n in ipairs(T.notes) do
    if n.msg:find("not every flow is active", 1, true) then return n.level == vim.log.levels.WARN end
  end
end))
ok("missing check is mentioned", T.noted("were not checked"))
eq("one deploy", #T.calls("sdk deploy"), 1)
local line = T.calls("sdk deploy")[1].line
ok("instance always passed, no force", line:find("--instance irmdev", 1, true) and not line:find("--force", 1, true))

-- production prompt
project("irm")
T.rules({ STATUS })
vim.cmd("NowSync sdk deploy")
ok("asks", T.wait(function() return #T.prompts == 1 end))
T.settle()
eq("no by default", #T.calls("sdk deploy"), 0)

-- conflict: --force only after an explicit choice, and production asks again
project("irm")
local conflict = { code = "E_INSTANCE_CHANGED", error = "x", details = { changes = {
  { label = "Script Include Util", status = "changed", fields = { "script" } } }, instanceOnly = {} } }
T.rules({ STATUS, { match = "--force", out = { installed = true, app = { version = "1" },
  overwritten = { { label = "Script Include Util" }, { label = "Late change" } } } }, { match = "sdk deploy", err = conflict } })
T.answers = { 2, 2 }
T.picks = { "Overwrite" }
vim.cmd("NowSync sdk deploy")
ok("forced after the choice", T.wait(function() return #T.calls("--force") == 1 end))
eq("prompts: deploy, choice, overwrite", #T.prompts, 3)
ok("extra overwrites are reported", T.wait(function() return T.noted("Late change") end))
project()
T.rules({ STATUS, { match = "sdk deploy", err = conflict } })
vim.cmd("NowSync sdk deploy")
ok("conflict listed", T.wait(function() return lines():find("Script Include Util (script)", 1, true) end))
T.settle()
eq("cancel does not force", #T.calls("--force"), 0)

-- failed check, rejection, timeout
project()
T.rules({ STATUS, { match = "sdk deploy", err = { code = "E_CONFIRM_REQUIRED", error = "x", details = { checkFailed = true } } } })
vim.cmd("NowSync sdk deploy")
ok("offers a choice", T.wait(function() return vim.tbl_contains(T.prompts, "The check for instance changes failed:") end))
T.settle()
eq("no force", #T.calls("--force"), 0)
for code, text in pairs({ E_USER_REJECTED = "cancelled", E_TIMEOUT = "no clear answer", E_PRO_REQUIRED = "needs SN Utils Pro",
  E_PAUSED = "Resume", E_COMMAND_FAILED = "failed" }) do
  project()
  T.rules({ STATUS, { match = "sdk deploy", err = { code = code, error = "failed" } } })
  vim.cmd("NowSync sdk deploy")
  ok(code, T.wait(function() return T.noted(text) end))
  T.settle(80)
  eq(code .. " is not retried", #T.calls("sdk deploy"), 1)
end

-- pull: git protection, quickfix, modified buffers
p = project()
T.rules({ STATUS, { match = "sdk pull", err = { code = "E_CONFIRM_REQUIRED", error = "x", details = { uncommitted = { "src/x.now.ts" } } } } })
vim.cmd("NowSync sdk pull")
ok("files listed", T.wait(function() return lines():find("src/x.now.ts", 1, true) end))
T.settle()
eq("no force without a yes", #T.calls("--force"), 0)
p = project()
vim.o.autoread = true
T.rules({ STATUS, { match = "sdk pull", write = { [p .. "/src/x.now.ts"] = "from instance" },
  out = { changes = {}, applied = { { path = "src/x.now.ts", status = "modified" } },
    notPulled = { { label = "UI Page X", status = "changed", reason = "generated" } } } } })
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "unsaved" })
local buf = vim.api.nvim_get_current_buf()
T.answers = { 3 }
vim.cmd("NowSync sdk pull")
ok("pulled", T.wait(function() return T.noted("Pulled 1 file") end))
eq("quickfix", vim.fn.getqflist()[1].text, "modified")
eq("unsaved buffer kept", vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "unsaved" })
ok("unconverted records shown", lines():find("UI Page X", 1, true))

-- preview
project()
T.rules({ STATUS, { match = "--dry-run", out = { changes = { { path = "src/util.js", status = "modified" } }, dryRun = true } } })
vim.cmd("NowSync sdk preview")
ok("preview lists files", T.wait(function() return lines():find("src/util.js", 1, true) end))

-- checks before snu is called
p = project()
require("nowsync.bridge").bridge_cwd = function() return "/somewhere/else" end
T.rules({ STATUS })
vim.cmd("NowSync sdk deploy")
ok("outside the bridge folder", T.wait(function() return T.noted("outside the bridge folder") end))
eq("snu not asked", #T.calls("sdk"), 0)
p = project()
T.write(p .. "/node_modules/@servicenow/sdk/package.json", '{"version":"3.0.0"}')
vim.cmd("NowSync sdk deploy")
ok("unsupported sdk", T.wait(function() return T.noted("not supported") end))

-- panel, instance choice, record under the cursor
p = project()
T.write(p .. "/.snu/deployed.json", '{"instance":"irmdev","deployedAt":"2020-01-01T00:00:00.000Z"}')
T.write(p .. "/dist/app/update/sys_script_include_" .. T.ID .. ".xml", "<record_update><sys_script_include><name>Util</name><sys_id>"
  .. T.ID .. "</sys_id></sys_script_include></record_update>")
T.write(p .. "/src/fluent/generated/keys.ts", "'my-rule': {\n table: 'sys_script'\n id: '" .. T.ID .. "'\n}")
vim.cmd("NowSync sdk open")
eq("record url", T.opened[1], "https://irmdev.service-now.com/sys_script.do?sys_id=" .. T.ID)
vim.cmd("NowSync sdk instance otherdev")
vim.cmd("NowSync sdk status")
ok("panel", lines():find("Demo  x_demo  1.0.0", 1, true) and lines():find("otherdev", 1, true) and lines():find("Util", 1, true)
  and lines():find("src/x.now.ts", 1, true))

-- Windows: realpath returns native separators, and one folder can be spelled in more than one case
p = project()
local util, realpath = require("nowsync.util"), vim.uv.fs_realpath
util.is_windows = function() return true end
vim.uv.fs_realpath = function(f)
  local r = realpath(f)
  return r and (r:gsub("/", "\\"))
end
T.rules({ STATUS, { match = "sdk deploy", out = { installed = true, app = { version = "1" } } } })
vim.cmd("NowSync sdk deploy")
ok("native separators are inside the bridge folder", T.wait(function() return T.noted("Deployed Demo") end, 2000))
local alias = T.root .. "/apps/DEMO"
vim.uv.fs_symlink(p, alias) -- already the same folder where names ignore case
vim.cmd("NowSync sdk instance otherdev")
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "unsaved" })
require("nowsync.sdk").deploy(alias)
ok("unsaved file found in another case", T.wait(function() return #T.prompts == 1 end, 2000))
T.settle()
eq("cancel stops the deploy", #T.calls("sdk deploy"), 1)
T.answers = { 3 }
require("nowsync.sdk").deploy(alias)
ok("chosen instance kept in another case", T.wait(function() return #T.calls("--instance otherdev") == 1 end, 2000))
require("nowsync.bridge").bridge_cwd = function() return T.root .. "/app" end
T.wait(function() return #vim.tbl_filter(function(n) return n.msg:find("Deployed", 1, true) end, T.notes) == 2 end)
require("nowsync.sdk").deploy(p)
ok("a sibling folder with the same prefix is outside", T.wait(function() return T.noted("outside the bridge folder") end))
vim.uv.fs_realpath = realpath
