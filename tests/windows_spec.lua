-- A real Node child forwards argv to the Lua stub. Only lookup is simulated on Unix.
local system, env_path = vim.system, vim.env.PATH
local health, fn = vim.health, vim.fn.system
local eq, ok = T.eq, T.ok
T.fresh()
local util = require("nowsync.util")
local cfg = require("nowsync.config").options
util.is_windows = function() return true end
util.snu_cmd = T.snu_cmd
local dir = T.stub .. "/Node Tools"
local pkg = dir .. "/node_modules/@snutils/snu"
local entry = pkg .. "/test cli.js"
local windows = vim.fn.has("win32") == 1
local node = vim.fn.exepath(windows and "node.exe" or "node")
assert(node ~= "", "Node.js is required for the npm shim tests")
local exepath, executable = vim.fn.exepath, vim.fn.executable
local paths = { snu = dir .. "/snu.cmd", npm = dir .. "/npm.cmd", npx = dir .. "/npx.cmd", node = node }
for _, name in ipairs({ "snu", "npm", "npx" }) do T.write(paths[name], "exit /b 99\r\n") end
local function lookup(name)
  if name == node then return node end
  return paths[name:gsub("%.exe$", ""):gsub("%.cmd$", "")] or ""
end
vim.fn.exepath = lookup
vim.fn.executable = function(name) return vim.fn.exepath(name) == "" and 0 or 1 end
local success, err = xpcall(function()
  local cmd, reason = util.snu_cmd()
  ok("unresolved shim fails closed", not cmd and reason:find("snu_cmd"))
  local failure
  util.snu({ "test" }, {}, function(_, _, res) failure = res.stderr end)
  ok("resolution error reaches caller", T.wait(function() return failure and failure:find("snu_cmd") end))
  cfg.snu_cmd = { "custom.cmd", "fixed" }
  eq("explicit command", util.snu_cmd(), cfg.snu_cmd)
  cfg.snu_cmd = nil
  T.write(pkg .. "/package.json", [[{"bin":"bad.cmd"}]])
  T.write(pkg .. "/bad.cmd", "exit /b 99")
  eq("non-JavaScript bin rejected", util.snu_cmd(), nil)
  T.write(entry, [[
const {spawnSync} = require('node:child_process');
const r = spawnSync(process.env.TEST_NVIM, ['-l', process.env.TEST_STUB, ...process.argv.slice(2)], {stdio:'inherit'});
process.exit(r.status ?? 1);
]])
  vim.env.TEST_NVIM = vim.v.progpath
  vim.env.TEST_STUB = vim.fn.getcwd() .. "/tests/stub_snu.lua"
  for _, bin in ipairs({ "test cli.js", { snu = "./test cli.js" } }) do
    T.write(pkg .. "/package.json", vim.json.encode({ bin = bin }))
    eq("node and package entry", util.snu_cmd(), { node, entry })
  end
  if windows then
    vim.env.PATH = dir .. ";" .. env_path
    vim.fn.exepath, vim.fn.executable = exepath, executable
    -- PATHEXT can decide the case of the extension, so compare the file and not its spelling
    eq("the shim is found on PATH", vim.uv.fs_realpath(exepath("snu")), vim.uv.fs_realpath(paths.snu))
  end
  local args = { "query", 'name=A B^x=1 & %PATH% | "quoted"' }
  assert(vim.deep_equal(util.snu_cmd(), { node, entry }))
  local done
  util.snu(args, {}, function(sent) done = sent end)
  ok("stub completed", T.wait(function() return done end))
  eq("literal argv", (T.calls()[1] or {}).args, args)
  vim.env.PATH = env_path
  vim.fn.exepath = lookup
  vim.fn.executable = function(name) return lookup(name) == "" and 0 or 1 end

  local npm = dir .. "/node_modules/npm"
  T.write(npm .. "/package.json", '{"bin":{"npm":"npm.js","npx":"npx.js"}}')
  T.write(npm .. "/npm.js", "")
  T.write(npm .. "/npx.js", "")
  local calls = {}
  vim.system = function(argv)
    table.insert(calls, argv)
    return { wait = function() return { code = 0, stdout = "" } end }
  end
  vim.health = setmetatable({}, { __index = function() return function() end end })
  vim.fn.system = function(argv) table.insert(calls, argv) return "v22" end
  require("nowsync.health").check()
  vim.health, vim.fn.system = health, fn
  eq("health version via node", calls[2], { node, entry, "--version" })
  calls = {}
  paths.snu = nil
  require("nowsync.types").install()
  eq("npm install via node", vim.list_slice(calls[1], 1, 3), { node, npm .. "/npm.js", "install" })
  calls = {}
  cmd, reason = util.snu_cmd()
  ok("missing snu says how to install it", not cmd and reason:find("npm install -g @snutils/snu", 1, true))
  eq("and starts nothing", calls, {})
end, debug.traceback)
vim.fn.exepath, vim.fn.executable = exepath, executable
vim.system, vim.env.PATH = system, env_path
vim.health, vim.fn.system = health, fn
assert(success, err)

T.fresh({ open_on_push = true })
util = require("nowsync.util")
util.is_windows = function() return true end
local path = require("nowsync.path")
local rel = "acmedev/global/sys_script_include/My Script.script.js"
local win = rel:gsub("/", "\\")
local info = path.parse("c:\\MY Files\\" .. win, "C:/My Files")
eq("drive and root case", info and info.name, "My Script")
eq("device from generated name", util.file_name("NUL"), "")
eq("different drive", path.parse("D:/" .. rel, "C:/"), nil)
eq("drive root", (path.parse("C:/" .. rel, "C:/") or {}).instance, "acmedev")
eq("CLI separators", util.in_root(win), T.root .. "/" .. rel)
for _, name in ipairs({ "con", "Nul.js", "PRN", "aux.txt", "Com1", "LPT9.js", "CON .js", "x.", "x ", "a?", "a|" }) do
  eq("unsafe " .. name, util.is_segment(name), false)
end
ok("ordinary name", util.is_segment("COM10.js"))
local f = T.file(rel, "mine")
local queue = require("nowsync.queue")
queue.add(f, { held = true })
local alias = T.root:upper() .. "/" .. rel
require("nowsync.known").mark(f)
ok("known recognizes alternate root", require("nowsync.known").get(alias))
ok("queue recognizes alternate root case", queue.get(alias))
T.write(f, "clicked")
T.write(T.log, "[snu] Saved " .. win .. " (pushed from acmedev)\r\n")
require("nowsync.watch").drain()
eq("CRLF click", util.buf_for(alias), vim.api.nvim_get_current_buf())
vim.bo.modified = true
ok("case insensitive overwrite guard", #require("nowsync.sync").at_risk(alias) > 0)
vim.bo.modified = false
eq("queue cleared", queue.get(f), nil)
local copies = vim.fn.glob(vim.fn.stdpath("state") .. "/nowsync/backup/*My Script.script.js*", true, true)
ok("backup uses separators as delimiters", copies[1] and copies[1]:find("acmedev__global__", 1, true))
eq("backup stays flat", T.read(copies[1] or ""), "mine")
ok("atomic replace with loaded buffer", util.write_file(f, "new", true))
eq("replaced", T.read(f), "new")
local rename = vim.uv.fs_rename
vim.uv.fs_rename = function() return nil, "EBUSY" end
eq("locked target fails safely", util.write_file(f, "lost", true), false)
require("nowsync.sync").rename(f, "Other")
vim.uv.fs_rename = rename
eq("locked file intact", T.read(f), "new")
eq("failed rename leaves buffer alone", util.buf_for(f), vim.api.nvim_get_current_buf())

local root = "C:\\My Files"
eq("native root separators", (path.parse(root .. "\\" .. win, root) or {}).name, "My Script")
local real = vim.uv.fs_realpath
vim.uv.fs_realpath = function(p) return p == T.root and "C:/" or "C:/" .. rel end
eq("drive root containment", util.in_root(rel), f)
vim.uv.fs_realpath = real
local map = path.parse(f).map
vim.uv.fs_rename = function(from, to)
  if to == map then return nil, "EBUSY" end
  return rename(from, to)
end
require("nowsync.sync").rename(f, "Other")
vim.uv.fs_rename = rename
eq("locked map keeps original file", T.read(f), "new")
eq("locked map keeps original buffer", util.buf_for(f), vim.api.nvim_get_current_buf())

-- A buffer can use a different spelling of the same root.
local buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(buf, T.root:upper() .. "/acmedev/global/sys_script/Example.script.js")
vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "current.update();" })
vim.api.nvim_exec_autocmds("TextChanged", { buffer = buf })
local ns = require("nowsync.lint").ns
ok("lint accepts alternate root case", T.wait(function() return #vim.diagnostic.get(buf, { namespace = ns }) > 0 end, 1000))
