-- Headless tests: nvim -l tests/run.lua [spec name]   (from the repo root)
-- Every snu call goes to tests/stub_snu.lua; no bridge or instance is ever contacted.
local function canonical(path)
  return vim.fs.normalize(assert(vim.uv.fs_realpath(path)))
end

local repo = canonical(vim.fn.getcwd())
vim.opt.rtp:prepend(repo)
vim.cmd.source(vim.fn.fnameescape(repo .. "/plugin/nowsync.lua"))

-- Private state/cache dirs, set before any plugin module reads stdpath().
local base = vim.fn.tempname()
vim.fn.mkdir(base, "p")
base = canonical(base)
for _, k in ipairs({ "STATE", "CACHE", "DATA", "CONFIG" }) do
  vim.env["XDG_" .. k .. "_HOME"] = base .. "/" .. k:lower()
  vim.fn.mkdir(vim.fn.stdpath(k:lower()), "p")
end

local T = { failures = 0, count = 0 }
_G.T = T

function T.eq(name, got, want)
  T.count = T.count + 1
  if not vim.deep_equal(got, want) then
    T.failures = T.failures + 1
    io.stderr:write(("FAIL [%s] %s\n  got:  %s\n  want: %s\n"):format(T.spec, name, vim.inspect(got), vim.inspect(want)))
  end
end

function T.ok(name, cond) T.eq(name, cond and true or false, true) end

-- UI stand-ins: prompts take queued answers and otherwise the default (No).
vim.notify = function(msg, level) table.insert(T.notes, { msg = msg, level = level }) end
vim.fn.confirm = function(msg, _, default)
  table.insert(T.prompts, msg)
  return table.remove(T.answers, 1) or default or 0
end
vim.ui.select = function(items, opts, cb)
  table.insert(T.prompts, opts and opts.prompt or "")
  local want = table.remove(T.picks, 1)
  for i, it in ipairs(items) do
    local label = opts and opts.format_item and opts.format_item(it) or tostring(it)
    if want and label:find(want, 1, true) then return cb(it, i) end
  end
  cb(nil)
end
vim.ui.input = function(opts, cb)
  table.insert(T.prompts, opts and opts.prompt or "")
  cb(table.remove(T.inputs, 1))
end
vim.ui.open = function(url) table.insert(T.opened, url) end

function T.noted(text)
  for _, n in ipairs(T.notes) do
    if n.msg:find(text, 1, true) then return true end
  end
  return false
end

function T.write(p, content)
  vim.fn.mkdir(vim.fs.dirname(p), "p")
  local fd = assert(io.open(p, "wb"))
  fd:write(content)
  fd:close()
end

function T.read(p)
  local fd = io.open(p, "rb")
  if not fd then return nil end
  local s = fd:read("*a")
  fd:close()
  return s
end

function T.rules(rules)
  T.rule_gen = (T.rule_gen or 0) + 1
  for i, r in ipairs(rules) do r.id = T.rule_gen .. "_" .. i end
  T.write(T.stub .. "/rules.json", vim.json.encode(rules))
end

--- Recorded snu calls whose command line contains `match`.
function T.calls(match)
  local out, files = {}, {}
  for name in vim.fs.dir(T.stub .. "/calls") do
    if name:match("%.json$") then table.insert(files, name) end
  end
  table.sort(files)
  for _, name in ipairs(files) do
    local c = vim.json.decode(T.read(T.stub .. "/calls/" .. name))
    c.line = table.concat(c.args, " ")
    if not match or c.line:find(match, 1, true) then table.insert(out, c) end
  end
  return out
end

function T.wait(fn, ms) return (vim.wait(ms or 5000, fn, 10)) end
function T.settle(ms) vim.wait(ms or 150, function() return false end, 10) end

T.ID = ("a"):rep(32)
T.ID2 = ("b"):rep(32)

--- Fresh workspace, stub and plugin state.
function T.fresh(opts)
  if package.loaded["nowsync"] and require("nowsync").teardown then require("nowsync").teardown() end
  for name in pairs(package.loaded) do
    if name:match("^nowsync") then package.loaded[name] = nil end
  end
  vim.cmd("silent! %bwipeout!")
  while vim.fn.getcharstr(0) ~= "" do end -- keys a snippet of the last spec left behind
  T.root, T.stub = vim.fn.tempname() .. "/ws", vim.fn.tempname()
  vim.fn.mkdir(T.root, "p")
  vim.fn.mkdir(T.stub, "p")
  T.root, T.stub = canonical(T.root), canonical(T.stub)
  T.log = T.stub .. "/bridge.log"
  vim.env.NOWSYNC_STUB_DIR = T.stub
  T.notes, T.prompts, T.answers, T.picks, T.opened, T.inputs = {}, {}, {}, {}, {}, {}
  T.rules({})
  T.snu_cmd = require("nowsync.util").snu_cmd
  require("nowsync.util").snu_cmd = function() return { vim.v.progpath, "-l", repo .. "/tests/stub_snu.lua" } end
  require("nowsync").setup(vim.tbl_extend("force", {
    root = T.root,
    auto_start_bridge = false,
    open_on_push = false,
    monitor_external = false,
    log_file = T.log,
  }, opts or {}))
  return T.root
end

--- Create a mapped file (sys_id = false: unmapped) and return its path.
function T.file(rel, content, sys_id)
  local p = T.root .. "/" .. rel
  T.write(p, content or "var a;")
  local inst, scope, tbl, rest = rel:match("^([^/]+)/([^/]+)/([^/]+)/(.+)$")
  if sys_id ~= false then
    local map = table.concat({ T.root, inst, scope, tbl, "_map.json" }, "/")
    local m = vim.json.decode(T.read(map) or "{}")
    m[rest:match("^([^./]+)")] = sys_id or T.ID
    T.write(map, vim.json.encode(m))
  end
  return p
end

local only = arg and arg[1]
for _, f in ipairs(vim.fn.sort(vim.fn.glob(repo .. "/tests/*_spec.lua", true, true))) do
  T.spec = vim.fs.basename(f):gsub("_spec%.lua$", "")
  if not only or only == T.spec then
    local ok, err = xpcall(dofile, debug.traceback, f)
    if not ok then
      T.failures, T.count = T.failures + 1, T.count + 1
      io.stderr:write(("ERROR [%s] %s\n"):format(T.spec, err))
    end
  end
end

vim.fn.delete(base, "rf")
io.stdout:write(("%d/%d passed\n"):format(T.count - T.failures, T.count))
os.exit(T.failures == 0 and 0 or 1)
