local api = vim.api
local cmd = vim.cmd
T.fresh({ push_on_save = false })
cmd("NowSync compare uat")
T.eq("requires synced field", #T.calls(), 0)
local file = T.file("irmdev/global/sys_script_include/MyUtils.script.js", "disk")
vim.fn.mkdir(T.root .. "/irmuat")
cmd.edit(file)
vim.o.winbar = "mine"
local source = api.nvim_get_current_buf()
local function change(text) api.nvim_buf_set_lines(0, 0, -1, false, { text }) end
change("unsaved")
for _, name in ipairs({ "IRMDEV", "-flag", "bad.", "a/b", "a b", "x-", ("x"):rep(64) }) do
  cmd("NowSync compare " .. name)
end
T.settle()
T.eq("reject own and invalid", #T.calls(), 0)
T.eq("completion", require("nowsync").complete("ir", "NowSync compare! ir"), { "irmuat" })

local function field(value) return { match = "record get", out = { record = { script = value } } } end
local function opened() return #api.nvim_list_tabpages() == 2 end
local function remote()
  assert(T.wait(opened))
  cmd("wincmd h")
  return api.nvim_get_current_buf()
end
local function bar(str) return vim.wo.winbar:find(str, 1, true) end
local function save(...)
  T.answers = { ... }
  if vim.bo.readonly then cmd("silent! write!") else cmd.write() end
end
local function writes() return #T.calls("record update") end

T.rules({ field({ value = "old\r\nline\r\n" }) })
cmd("NowSync compare irmuat")
assert(T.wait(opened))
T.ok("source label", bar("IRMDEV  sys_script_include/MyUtils.script"))
T.eq("live buffer", api.nvim_get_current_buf(), source)
T.eq("unsaved text", api.nvim_get_current_line(), "unsaved")
T.ok("targeted get", T.calls("record get sys_script_include " .. T.ID .. " --fields script --instance irmuat")[1])
local buf = remote()
T.ok("read only", vim.bo.readonly and not vim.bo.modifiable and bar("IRMUAT  read-only"))
T.eq("special buffer", vim.bo.buftype, "acwrite")
T.ok("outside workspace", not require("nowsync.path").parse(api.nvim_buf_get_name(buf)))
save(2)
T.settle()
T.eq("forced write blocked", writes(), 0)
T.eq("no preflight", #T.calls(), 1)
T.eq("saved prefix", T.read(vim.fn.stdpath("state") .. "/nowsync/compare-with"), "irmuat")
cmd("wincmd l")
cmd("NowSync compare-edit")
cmd("wincmd h")
T.ok("editable", vim.bo.modifiable and not vim.bo.readonly and bar("EDITABLE: :w writes to irmuat"))
change("changed")
T.answers = {}
cmd("NowSync compare-edit")
T.ok("keep changes", vim.bo.modified and bar("EDITABLE"))
T.answers = { 2 }
cmd("NowSync compare-edit")
T.ok("discard", not vim.bo.modified and bar("read-only"))
T.eq("restored", api.nvim_get_current_line(), "old")
save(2)
T.settle()
T.eq("still blocked", writes(), 0)
cmd.close()
T.eq("restore winbar", vim.wo.winbar, "mine")
cmd.tabclose()

T.rules({ field("old\r\nline\r\n") })
cmd("NowSync compare!")
remote()
T.ok("remember target", bar("IRMUAT  EDITABLE"))
change("new")
save(1)
T.ok("always asks", T.prompts[#T.prompts]:find("irmuat") and T.prompts[#T.prompts]:find(T.ID))
T.ok("declined", vim.bo.modified and writes() == 0)
T.answers = {}
cmd("silent! wa")
T.settle()
T.eq("wa cannot silently push", writes(), 0)
save(2)
T.ok("confirmed", T.wait(function() return not vim.bo.modified end))
T.eq("exact update", T.calls("record update sys_script_include " .. T.ID .. " script --instance irmuat")[1].stdin, "new\r\n")
T.eq("no queue", require("nowsync.queue").get(api.nvim_buf_get_name(0)), nil)
T.eq("no target folder", vim.uv.fs_stat(T.root .. "/irmuat/global"), nil)
change("later")
T.rules({ field("outside") })
T.picks = { "Keep edits" }
save(2)
T.ok("conflict", T.wait(function() return T.prompts[#T.prompts]:find("reload") end))
T.ok("preserved", vim.bo.modified and api.nvim_get_current_line() == "later")
T.picks = { "Reload" }
save(2)
T.ok("reload", T.wait(function() return api.nvim_get_current_line() == "outside" end))
T.eq("no stale update", writes(), 1)
change("next")
T.rules({ field("outside"), { match = "record update", out = { persisted = { script = "wrong" } } } })
save(2)
T.ok("not confirmed", T.wait(function() return T.noted("not confirmed") end))
T.settle()
T.ok("dirty without retry", vim.bo.modified and writes() == 2)
T.eq("no final newline", T.calls("record update")[2].stdin, "next")
T.rules({ field("outside") })
T.notes = {}
save(2)
cmd("NowSync compare-edit")
T.ok("locked during write", bar("EDITABLE"))
change("newer")
T.ok("sent", T.wait(function() return T.noted("Pushed") and writes() == 3 end))
T.settle()
T.ok("newer edits dirty", vim.bo.modified)
cmd("tabclose!")

local function failure(code) return { match = "record get", err = { code = code }, once = true } end
for _, code in ipairs({ "E_BROWSER_DISCONNECTED", "E_UNKNOWN_INSTANCE" }) do
  T.rules({ failure(code) })
  T.picks, T.opened = { "Open" }, {}
  cmd("NowSync compare other")
  T.ok("browser offer", T.wait(function() return #T.opened > 0 end))
  T.eq("target url", T.opened[1], "https://other.service-now.com/sys_script_include.do?sys_id=" .. T.ID)
  for _, word in ipairs({ "ScriptSync", "/token", "Approve", "local file", ":w" }) do
    T.ok(word, T.prompts[#T.prompts]:find(word, 1, true))
  end
end
-- What snu 0.6.9 really answers for a workspace folder without a live session, and for a 401.
for _, e in ipairs({ { code = "E_COMMAND_FAILED", error = "Missing instance URL or authentication token" },
  { code = "E_ACL", error = "User Not Authenticated" } }) do
  T.rules({ { match = "record get", err = e } })
  T.picks, T.opened = { "Open" }, {}
  cmd("NowSync compare other")
  T.ok("session offer: " .. e.error, T.wait(function() return #T.opened > 0 end))
end
-- The remembered instance is this file's own: ask instead of refusing.
T.write(vim.fn.stdpath("state") .. "/nowsync/compare-with", "irmdev")
T.inputs, T.prompts = {}, {}
cmd("NowSync compare!")
T.ok("asks for another instance", (T.prompts[1] or ""):find("Compare with instance"))

T.rules({ field(nil) })
cmd("NowSync compare other")
T.ok("missing field", T.wait(function() return T.noted("field missing or access denied") end))
T.eq("missing field does not prove ACL denial", T.noted("(ACL)"), false)
T.eq("no diff for missing field", opened(), false)
T.rules({ failure("E_NOT_FOUND"), { match = "query", out = { records = { { sys_id = "abc" }, { sys_id = T.ID2 } } } },
  field("") })
T.answers, T.picks = { 2 }, { T.ID2 }
cmd("NowSync compare! other")
remote()
T.ok("scoped query", T.calls("query sys_script_include name=MyUtils^sys_scope.scope=global")[1])
T.ok("different id", bar("DIFFERENT RECORD " .. T.ID2))
T.ok("empty allowed", T.wait(function() return T.noted("empty field") end))
change("first")
save(2)
T.ok("chosen id", T.wait(function() return #T.calls("record update sys_script_include " .. T.ID2) == 1 end))
T.ok("confirmed match", T.wait(function() return not vim.bo.modified end))
cmd("tabclose!")
vim.o.winbar = ""

T.rules({ failure("E_NOT_FOUND") })
T.answers = { 1 }
local n = #T.prompts
cmd("NowSync compare other")
T.ok("offer fallback", T.wait(function() return #T.prompts > n end))
T.eq("decline search", #T.calls("query"), 1)
T.rules({ failure("E_NOT_FOUND"), { match = "query", out = { records = {} } } })
T.answers = { 2 }
cmd("NowSync compare other")
T.ok("no match", T.wait(function() return T.noted("No matching record") end))
T.eq("no tab", opened(), false)

T.rules({ field("before") })
cmd("NowSync compare! irmdev2")
remote()
change("after")
T.rules({ failure("E_ACL") })
T.notes = {}
save(2)
T.ok("ACL on recheck", T.wait(function() return T.noted("unreadable") end))
T.ok("explicit ACL remains identified", T.noted("(ACL)"))
T.eq("never sent", #T.calls("record update sys_script_include " .. T.ID .. " script --instance irmdev2"), 0)
T.rules({ field("before"), { match = "record update", err = { code = "E_TIMEOUT" } } })
save(2)
T.ok("timeout", T.wait(function() return T.noted("not confirmed") end))
T.settle()
T.ok("timeout dirty", vim.bo.modified)
T.eq("no retry on timeout", #T.calls("record update sys_script_include " .. T.ID .. " script --instance irmdev2"), 1)
cmd("tabclose!")

require("nowsync.instance").remember({ instances = { { name = "ctxdev", url = "https://ctxdev.service-now.com" } } })
T.eq("context completion", require("nowsync").complete("ctx", "NowSync compare ctx"), { "ctxdev" })
T.rules({ field("old") })
cmd("NowSync compare ctxdev")
remote()
cmd("wincmd l")
cmd.close()
T.eq("closing source restores winbar", vim.wo.winbar, "")
cmd("tabclose!")

-- Without a name, compare stays the comparison with an earlier version.
cmd.edit(file)
local before = #T.calls()
cmd("NowSync compare")
T.settle(300)
for i, c in ipairs(T.calls()) do
  if i > before then T.ok("plain compare stays on its own instance", c.line:find("--instance irmdev", 1, true) and not c.line:find("irmdev2")) end
end
T.ok("plain compare looks for versions", #T.calls() > before)
