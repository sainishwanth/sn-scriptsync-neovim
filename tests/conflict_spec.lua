local eq, ok = T.eq, T.ok
local rel = "irmdev/global/sys_script_include/A.script.js"
local q, f
local function fresh(base, opts)
  T.fresh(opts)
  q = require("nowsync.queue")
  f = T.file(rel, base or "mine")
  if base then
    require("nowsync.sync").pulled_files({ { files = { { path = rel } } } })
    T.write(f, "mine")
  end
end

local function get(value)
  return { match = "record get", out = { record = { script = value } } }
end

local function idle()
  ok("check finished", T.wait(function() return not q.busy() end))
  T.settle(30)
end

local function push(value, answer)
  T.rules({ get(value) })
  T.picks = { answer }
  q.sync({ f })
  idle()
end

fresh()
vim.cmd.edit(f)
T.rules({ get("other") })
vim.cmd("NowSync push!")
idle()
ok("unknown baseline explained", T.prompts[1]:find("does not know") and not T.prompts[1]:find("Conflict"))
eq("default cancels", { q.get(f).state, #T.calls("record update") }, { "held", 0 })
push("mine\r\n")
eq("already there", { #T.prompts, #T.calls("record update"), q.get(f) }, { 1, 0 })
T.write(f, "new\r\nline\n")
push({ value = "mine" })
eq("sends exact bytes", T.calls("record update")[1].stdin, "new\r\nline\n")
T.write(f, "next")
push("new\nline\n\n")
ok("extra blank line matters", q.get(f).reason:find("Conflict"))
push("new\nline")
eq("confirmed push advanced baseline", #T.calls("record update"), 2)

fresh("original")
push("other", "Show diff")
ok("diff keeps held", vim.wo.diff and q.get(f).held)
eq("diff uses checked text without fetching again", #T.calls("record get"), 1)
vim.cmd.tabonly()
local first = get("other")
first.once = true
T.rules({ first, get("third") })
T.picks = { "Overwrite" }
q.sync({ f })
idle()
ok("changed again", q.get(f).reason:find("again"))
eq("overwrite stopped", #T.calls("record update"), 0)
push("third", "Overwrite")
eq("stable overwrite rechecks", { #T.calls("record get"), #T.calls("record update"), q.get(f) }, { 5, 1 })

fresh("old")
for _, rule in ipairs({
  { match = "record get", err = { code = "E_ACL", error = "denied" } },
  get(nil), get({ display_value = "old" }), { match = "record get", out = "invalid" },
}) do
  T.rules({ rule })
  q.sync({ f })
  idle()
  ok("read failure held with reason", q.get(f).held and q.get(f).reason:find("Could not read"))
end
eq("unreadable never prompts or writes", { #T.prompts, #T.calls("record update") }, { 0, 0 })

fresh("old", { sync_delay = 0.05 })
T.rules({ get("other") })
q.add(f)
ok("timer holds conflict", T.wait(function() return q.get(f).held end))
eq("timer never prompts or writes", { #T.prompts, #T.calls("record update") }, { 0, 0 })

fresh("old")
local dir = "irmdev/x/sp_widget/W/"
local fields = {}
for _, name in ipairs({ "css", "template", "script" }) do
  local file = T.file(dir .. name .. ".js", "old", T.ID2)
  require("nowsync.known").synced(file)
  T.write(file, name)
  table.insert(fields, file)
end
T.rules({ { match = "record get sp_widget", out = { record = { css = "css", template = "other", script = "old" } } },
  get("other") })
q.sync({ f, unpack(fields) })
idle()
eq("one read per record", #T.calls("record get"), 2)
ok("reads all fields", T.calls("record get sp_widget")[1].line:find("--fields css,script,template", 1, true))
eq("only safe change sent", { #T.calls("record update"), T.calls("record update")[1].stdin }, { 1, "script" })
eq("two conflicts held", { #q.list(), q.get(f).held, q.get(fields[2]).held }, { 2, true, true })
ok("summary without prompts", #T.prompts == 0 and T.noted("2 not pushed"))

fresh("old")
T.rules({ get("changed") })
q.sync({ f })
require("nowsync.save").on_exit()
q.teardown()
q.restore()
ok("exit persists conflict", q.get(f).held and q.get(f).reason:find("Conflict"))
eq("exit never prompts or writes", { #T.prompts, #T.calls("record update") }, { 0, 0 })

fresh("old")
package.loaded["nowsync.known"] = nil
local other = require("nowsync.known")
local b = T.file("irmdev/global/sys_script_include/B.script.js", "second", T.ID2)
other.synced(b)
package.loaded["nowsync.known"] = nil
local loaded = require("nowsync.known")
eq("independent state survives reload", { loaded.previous(f, T.ID), loaded.previous(b, T.ID2) },
  { vim.fn.sha256("old"), vim.fn.sha256("second") })
eq("remapped file has no baseline", loaded.previous(f, T.ID2), nil)

-- A second editor pushes while the first still has an older buffer open.
fresh("old")
package.loaded["nowsync.known"] = nil
package.loaded["nowsync.conflict"] = nil
vim.cmd.edit(f)
local pinned = require("nowsync.known")
package.loaded["nowsync.known"] = nil
require("nowsync.known").synced(f, nil, "other")
package.loaded["nowsync.known"] = pinned
push("other")
eq("open editor retains its baseline", { q.get(f).held, #T.calls("record update") }, { true, 0 })

fresh("old")
first = get("other")
first.once = true
T.rules({ first, { match = "record get", err = { code = "E_TIMEOUT", error = "timeout" } } })
T.picks = { "Overwrite" }
q.sync({ f })
idle()
ok("failed overwrite recheck holds", q.get(f).reason:find("timeout") and #T.calls("record update") == 0)

fresh()
local css, tpl = T.file(dir .. "css.scss", "body{}"), T.file(dir .. "template.html", "<p/>")
local known = require("nowsync.known")
known.synced(css, nil, "old")
known.synced(tpl, nil, "old")
T.rules({ { match = "record get", out = { record = { css = "old", template = "old" } } } })
q.sync({ css, tpl })
idle()
eq("safe fields still batched", vim.json.decode(T.calls("record update-batch")[1].stdin),
  { css = "body{}", template = "<p/>" })

-- The question comes after the file is safely held, and a late answer can't push from a cleared queue.
fresh("old")
T.rules({ get("other") })
local late
local select = vim.ui.select
vim.ui.select = function(_, _, cb) late = cb end
q.sync({ f })
ok("asked", T.wait(function() return late end))
eq("held while the question is open", { q.busy(), q.get(f).state }, { false, "held" })
q.clear()
late("Overwrite")
T.settle()
eq("late answer after clear sends nothing", #T.calls("record update"), 0)
vim.ui.select = select

-- Neovim started by a helper for a click that is already logged
local function launched(age, extra)
  fresh()
  T.write(T.log, "[snu] Saved " .. rel .. " (pushed from irmdev)\n" .. (extra or ""))
  vim.uv.fs_utime(f, os.time() - age, os.time() - age)
  local watch = require("nowsync.watch")
  watch.stop()
  watch.start()
  return require("nowsync.known").previous(f, T.ID)
end
eq("clicked file is the baseline", launched(0), vim.fn.sha256("mine"))
eq("not when the file is from another time", launched(60), nil)
eq("not when something else was logged later", launched(0, "Bridge stopped\n"), nil)

-- Clicks are recorded without open_on_push.
fresh()
T.write(T.log, "[snu] Saved " .. rel .. " (pushed from irmdev)\n")
ok("watcher records the click", T.wait(function()
  return require("nowsync.known").is_synced(f, "mine")
end))

fresh(nil, { conflict_check = false })
q.sync({ f })
idle()
eq("opt-out skips read", { #T.calls("record get"), #T.calls("record update") }, { 0, 1 })
