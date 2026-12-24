-- Keys, pickers, maps, diff views, bridge control and several Neovims.
local eq, ok = T.eq, T.ok
local D = "irmdev/global/sys_script_include/"

local function lines() return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n") end
local function press(k) vim.api.nvim_feedkeys(vim.keycode(k), "xm", false) end
local function on(text)
  for i, l in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
    if l:find(text, 1, true) then return vim.api.nvim_win_set_cursor(0, { i, 0 }) end
  end
  error("no line with " .. text .. " in:\n" .. lines())
end

-- queue keys
T.fresh({ conflict_check = false, sync_delay = 60 })
local a, b = T.file(D .. "A.script.js", "a"), T.file(D .. "B.script.js", "b", T.ID2)
local queue = require("nowsync.queue")
queue.add(a)
queue.add(b)
vim.cmd("NowSync queue")
ok("both listed", lines():find("Pending Saves: 2", 1, true))
press("p")
eq("p pauses", queue.paused, true)
eq("p stops the countdown", queue.deadline, nil)
press("p")
eq("p resumes", queue.paused, false)
ok("countdown is back", queue.deadline)
on("A.script")
press("d")
eq("d removes one", { queue.get(a), queue.get(b) ~= nil }, { nil, true })
ok("d keeps the file", vim.uv.fs_stat(a))
press("D")
eq("D asks", #T.prompts, 1)
ok("D keeps the queue by default", queue.get(b))
T.answers = { 2 }
press("D")
eq("D clears after Yes", #queue.list(), 0)
queue.add(b)
T.settle(50)
on("B.script")
T.rules({ { match = "record get", out = { record = { script = "theirs" } } } })
press("c")
ok("c opens a diff", T.wait(function() return vim.wo.diff end))
eq("c shows the local file", vim.fs.normalize(vim.api.nvim_buf_get_name(0)), b)
vim.cmd("tabonly")
vim.cmd("NowSync queue")
T.settle(50)
on("B.script")
press("s")
ok("s pushes one", T.wait(function() return #T.calls("record update") == 1 end))
queue.clear()
queue.add(b)
vim.cmd("NowSync queue")
press("S")
ok("S pushes all", T.wait(function() return #T.calls("record update") == 2 end))
ok("g? lists the keys", (function() press("g?") return T.noted("pause / resume auto-sync") end)())
press("q")
ok("q closes", vim.bo.filetype ~= "nowsync")

-- diff: the instance side is read-only, the file side stays editable
T.fresh()
a = T.file(D .. "A.script.js", "mine\nsame")
vim.cmd.edit(a)
T.rules({ { match = "record get", out = { record = { script = "theirs\r\nsame" } } } })
vim.cmd("NowSync diff")
ok("diff opens", T.wait(function() return #vim.api.nvim_tabpage_list_wins(0) == 2 end))
local wins = vim.api.nvim_tabpage_list_wins(0)
ok("both windows diff", vim.wo[wins[1]].diff and vim.wo[wins[2]].diff)
local left = vim.api.nvim_win_get_buf(wins[1])
eq("instance text", vim.api.nvim_buf_get_lines(left, 0, -1, false), { "theirs", "same" })
eq("instance side is read-only", vim.bo[left].modifiable, false)
eq("diff sends no write", #T.calls("record update"), 0)
T.rules({ { match = "record get", err = { code = "E_ACL", error = "no access" } } })
vim.cmd("tabonly")
vim.cmd("NowSync diff")
ok("unreadable field is reported", T.wait(function() return T.noted("no access") end))

-- refresh!
T.fresh()
a = T.file("irmdev/global/sp_widget/W/script.js", "old")
local css = T.root .. "/irmdev/global/sp_widget/W/css.scss"
T.write(css, "old")
vim.cmd.edit(a)
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "unsaved" })
local rel = "irmdev/global/sp_widget/W/"
T.rules({ { match = "pull sp_widget", write = { [a] = "new", [css] = "newcss" }, out = { records = { { sys_id = T.ID, name = "W",
  files = { { path = rel .. "script.js", action = "updated" }, { path = rel .. "css.scss", action = "updated" } } } } } } })
vim.cmd("NowSync refresh!")
T.settle()
eq("refresh! asks first", #T.prompts, 1)
eq("refresh! stops by default", { #T.calls("pull"), T.read(a) }, { 0, "old" })
T.answers = { 2 }
vim.cmd("NowSync refresh!")
ok("refresh! reads the record", T.wait(function() return T.noted("Refreshed 2 files") end))
eq("buffer shows the new text", lines(), "new")
eq("buffer is clean", vim.bo.modified, false)
eq("other field too", T.read(css), "newcss")
ok("only this record", T.calls("pull")[1].line:find("--sys-id " .. T.ID, 1, true))
T.settle()
eq("nothing is queued", #require("nowsync.queue").list(), 0)

-- pickers: file, scope tree, instance
T.fresh()
a = T.file(D .. "A.script.js", "a")
b = T.file("irmtest/x_app/sys_script/B.script.js", "b")
T.picks = { "irmtest", "B.script" }
vim.cmd("NowSync files")
eq("instance, then file", T.prompts, { "ServiceNow instance", "Synced files" })
eq("picked file opens", vim.fs.normalize(vim.api.nvim_buf_get_name(0)), b)
vim.cmd("enew")
T.prompts, T.picks = {}, { "irmdev", "global" }
vim.cmd("NowSync tree")
eq("instance, then scope", T.prompts, { "ServiceNow instance", "Scope" })
ok("tree opens", lines():find("irmdev / global", 1, true))
vim.cmd("close")
T.prompts, T.picks = {}, {}
vim.cmd("NowSync files")
eq("cancelled picker does nothing", { #T.prompts, #T.calls() }, { 1, 0 })

-- scope input
T.fresh()
T.file("irmdev/global/sys_script/A.script.js", "a")
vim.cmd("enew")
T.inputs = { "bad scope" }
vim.cmd("NowSync scope")
ok("bad scope refused", T.wait(function() return T.noted("Not a scope") end))
T.inputs = { "x_app" }
T.rules({ { match = "pull-scope", out = { outcome = "complete", totals = {} } } })
vim.cmd("NowSync scope")
ok("scope typed in is loaded", T.wait(function() return #T.calls("pull-scope x_app") == 1 end))
T.wait(function() return T.noted("Loaded x_app") end)

-- <Plug> maps: every map runs an existing command
T.fresh()
local seen = 0
for _, mode in ipairs({ "n", "x" }) do
  for _, m in ipairs(vim.api.nvim_get_keymap(mode)) do
    if m.lhs:match("^<Plug>%(nowsync%-") then
      seen = seen + 1
      local sub = m.rhs:match("NowSync ([%w!]+)")
      ok(m.lhs .. " has a command", sub and vim.tbl_contains(require("nowsync").complete(sub, "NowSync " .. sub), sub))
    end
  end
end
ok("maps exist", seen > 15)
vim.cmd.edit(T.file(D .. "A.script.js", "one\ntwo"))
press("<Plug>(nowsync-queue)")
ok("queue map", vim.api.nvim_buf_get_name(0):find("nowsync://queue", 1, true))
press("q")
vim.cmd.edit(T.root .. "/" .. D .. "A.script.js")
press("ggV<Plug>(nowsync-bg)")
ok("visual map takes the selection", lines():find("one", 1, true) and not lines():find("two", 1, true))

-- history: compare every local field of the record with one version
do
  T.fresh()
  local js = T.file("irmdev/global/sys_ui_action/U.script.js", "mine")
  T.file("irmdev/global/sys_ui_action/U.condition.js", "same")
  T.file("irmdev/global/sys_ui_action/U.client_script_v2.js", "local")
  vim.cmd.edit(js)
  local xml = ("<record_update><sys_ui_action action=\"INSERT_OR_UPDATE\"><script>old</script><condition>same</condition>"
    .. "<client_script_v2>older</client_script_v2><sys_id>%s</sys_id></sys_ui_action></record_update>"):format(T.ID)
  T.rules({
    { match = "--fields sys_update_name", out = { record = { sys_update_name = "sys_ui_action_" .. T.ID } } },
    { match = "query sys_update_xml", out = { records = {} } },
    { match = "query sys_update_version", out = { records = { { sys_id = T.ID2, state = "previous", sys_created_on = "2026-01-01 10:00:00" } } } },
    { match = "record get sys_update_version", out = { record = { payload = xml } } },
    { match = "context", out = { helper = { proFeatures = true } } },
  })
  local before = #vim.api.nvim_list_tabpages()
  vim.cmd("NowSync history")
  T.wait(function() return lines():find("2026-01-01 10", 1, true) end)
  on("previous")
  press("a")
  ok("equal fields are named", T.wait(function() return T.noted("No difference: condition") end))
  eq("one diff per differing field", #vim.api.nvim_list_tabpages() - before, 2)
  vim.cmd("silent! tabonly | silent! only")
end

-- bridge control
T.fresh()
T.rules({ { match = "status", out = { running = false } } })
vim.cmd("NowSync start")
ok("start", T.wait(function() return T.noted("Bridge started") end))
eq("detached", #T.calls("serve --detach"), 1)
T.notes = {}
local here = vim.uv.cwd()
local bridge = require("nowsync.bridge")
if vim.fn.has("linux") == 1 and vim.uv.fs_stat("/proc/self/cwd") then
  eq("Linux bridge cwd", bridge.bridge_cwd(vim.uv.os_getpid()), here)
else
  eq("no bridge cwd available", bridge.bridge_cwd(vim.uv.os_getpid()), nil)
  bridge.bridge_cwd = function() return here end
end
T.rules({ { match = "status", out = { running = true, pid = vim.uv.os_getpid(), hostKind = "standalone" } } })
vim.cmd("NowSync start")
ok("a bridge in another folder is reported", T.wait(function() return T.noted("already running from " .. here) end))
eq("not started twice", #T.calls("serve --detach"), 1)
vim.cmd("NowSync toggle")
ok("toggle stops a running one", T.wait(function() return T.noted("Bridge stopped") end))
T.rules({ { match = "status", out = { running = false } }, { match = "stop", err = "nope" } })
vim.cmd("NowSync toggle")
ok("toggle starts a stopped one", T.wait(function() return #T.calls("serve --detach") == 2 end))
vim.cmd("NowSync stop")
ok("stop failure is shown", T.wait(function() return T.noted("Stop failed") end))
vim.cmd("NowSync restart")
ok("restart starts again", T.wait(function() return #T.calls("serve --detach") == 3 end))
eq("restart stops first", #T.calls("stop"), 3)

T.fresh({ restart_cmd = { vim.v.progpath, "--version" } })
vim.cmd("NowSync restart")
ok("restart_cmd is used", T.wait(function() return T.noted("Bridge restarted") end))
eq("instead of snu", #T.calls(), 0)
T.fresh({ restart_cmd = { "nowsync-no-such-command" } })
local ran = pcall(vim.cmd, "NowSync restart")
ok("missing restart_cmd is reported", ran and T.wait(function() return T.noted("Restart failed") end))

-- several Neovims: only the one focused last opens clicks and queues outside changes
T.fresh({ open_on_push = true, monitor_external = true })
a = T.file(D .. "A.script.js", "a")
b = T.file(D .. "B.script.js", "b", T.ID2)
T.write(T.log, "")
local watch, claim = require("nowsync.watch"), vim.fn.stdpath("state") .. "/nowsync-active-pid"
watch.drain()
ok("watching", T.wait(function() return require("nowsync.monitor").watching() >= 4 end))
T.settle()
local other = vim.system({ vim.v.progpath, "--clean", "--headless", "-c", "sleep 20" })
T.write(claim, tostring(other.pid))
eq("other one is active", watch.is_active(), false)
T.write(a, "clicked")
T.write(T.log, "[snu] Saved " .. D .. "A.script.js (pushed from irmdev)\n")
T.write(b, "outside")
T.settle(1200)
ok("click is not opened here", vim.fs.normalize(vim.api.nvim_buf_get_name(0)) ~= a)
eq("outside change is not queued here", #require("nowsync.queue").list(), 0)
vim.api.nvim_exec_autocmds("FocusGained", {})
eq("focus takes over", watch.is_active(), true)
T.write(b, "outside again")
ok("now it is queued", T.wait(function() return require("nowsync.queue").get(b) ~= nil end))
T.write(claim, tostring(other.pid))
other:kill(9)
other:wait()
eq("a closed Neovim loses its claim", watch.is_active(), true)
require("nowsync").teardown()

-- unpushed text is kept when a click replaces the file
T.fresh({ open_on_push = true })
a = T.file(D .. "A.script.js", "mine, not pushed")
T.write(T.log, "")
watch = require("nowsync.watch")
watch.drain()
require("nowsync.queue").add(a, { held = true })
T.write(a, "from the browser")
T.write(T.log, "[snu] Saved " .. D .. "A.script.js (pushed from irmdev)\n")
watch.drain()
local copies = vim.fn.glob(vim.fn.stdpath("state") .. "/nowsync/backup/*A.script.js*", true, true)
eq("copy holds my text", T.read(copies[#copies] or ""), "mine, not pushed")
eq("click opens the file", vim.fs.normalize(vim.api.nvim_buf_get_name(0)), a)
eq("queue entry is gone", require("nowsync.queue").get(a), nil)

-- guard prompt on production: No is the default, and answering No sends nothing
T.fresh()
a = T.file("irm/global/sys_script_include/A.script.js", "a")
vim.cmd.edit(a)
vim.cmd("NowSync push")
T.settle()
eq("asked once, not sent", { #T.prompts, #T.calls("record update") }, { 1, 0 })
