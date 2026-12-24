-- A separate Neovim process: plain load, :wq, :wqa.
local eq, ok = T.eq, T.ok
local repo = vim.fn.getcwd()

local function child(cmds, opts)
  local init = T.stub .. "/init.lua"
  T.write(init, ([[
    vim.opt.rtp:prepend(%q)
    vim.opt.swapfile = false
    require("nowsync").setup(vim.tbl_extend("force", {
      root = %q, auto_start_bridge = false, open_on_push = false, monitor_external = true, log_file = %q,
      snu_cmd = { vim.v.progpath, "-l", %q },
    }, %s))
  ]]):format(repo, T.root, T.log, repo .. "/tests/stub_snu.lua", vim.inspect(opts or {})))
  local args = { vim.v.progpath, "--headless", "-u", init }
  for _, c in ipairs(cmds) do vim.list_extend(args, { "-c", c }) end
  return vim.system(args, { text = true }):wait(20000)
end

T.fresh()
local f = T.file("irmdev/global/sys_script_include/A.script.js", "a")
local res = child({ "NowSync info", "checkhealth nowsync", "helptags " .. vim.fn.fnameescape(repo .. "/doc"), "qa!" })
-- Neovim itself reports :checkhealth progress on stderr, worded differently in 0.10
eq("loads and quits cleanly", { res.code, (res.stderr:gsub("checkhealth: [^\n]*", "")
  :gsub("Running healthchecks%.%.%.", ""):gsub("%s+$", "")) }, { 0, "" })

T.fresh()
f = T.file("irmdev/global/sys_script_include/A.script.js", "a")
require("nowsync.known").synced(f)
T.rules({ { match = "record get", out = { record = { script = "a" } } }, { match = "record update", delay = 500 } })
res = child({ "edit " .. f, "call setline(1, 'b')", "wq" })
eq(":wq waits for the push", #T.calls("record update"), 1)
eq(":wq pushed the new text", T.calls("record update")[1].stdin, "b")

-- The child sees a baseline saved by another Neovim and exits without a conflict dialog.
T.fresh()
f = T.file("irmdev/global/sys_script_include/A.script.js", "a")
require("nowsync.known").synced(f)
T.rules({ { match = "record get", out = { record = { script = "other" } } } })
res = child({ "edit " .. f, "call setline(1, 'b')", "wq" })
eq(":wq exits without writing over a conflict", { res.code, #T.calls("record update") }, { 0, 0 })
require("nowsync.queue").restore()
local held = require("nowsync.queue").get(f)
ok(":wq restores the conflict reason", held and held.held and held.reason:find("Conflict"))

-- not pushed: kept for the next session
T.fresh()
f = T.file("irmdev/global/sys_script_include/A.script.js", "a")
require("nowsync.known").synced(f, nil, "old")
T.rules({ { match = "record get", out = { record = { script = "old" } } },
  { match = "record update", err = { code = "E_ACL", error = "no" } } })
child({ "edit " .. f, "wq" })
T.settle()
require("nowsync.queue").restore()
local e = require("nowsync.queue").get(f)
eq("failed push comes back held", e and e.state, "held")
ok("the user is told", T.wait(function() return T.noted("earlier session") end))

-- The real confirm dialog with real keys, in a terminal. The child records the question itself: on Windows its
-- screen can go to the output of this process instead of on_stdout.
local function press_guard(key)
  T.fresh()
  local file = T.file("irm/global/sys_script_include/A.script.js", "a")
  require("nowsync.known").synced(file, nil, "old")
  T.rules({ { match = "record get", out = { record = { script = "old" } } } })
  T.write(T.stub .. "/keys.lua", ([[
    vim.opt.rtp:prepend(%q)
    vim.opt.swapfile = false
    require("nowsync").setup({ root = %q, auto_start_bridge = false, open_on_push = false, monitor_external = false,
      log_file = %q, snu_cmd = { vim.v.progpath, "-l", %q } })
    local confirm = vim.fn.confirm
    vim.fn.confirm = function(msg, ...)
      local fd = assert(io.open(%q, "wb"))
      fd:write(msg)
      fd:close()
      return confirm(msg, ...)
    end
  ]]):format(repo, T.root, T.log, repo .. "/tests/stub_snu.lua", T.stub .. "/asked"))
  local job = vim.fn.jobstart({ vim.v.progpath, "-u", T.stub .. "/keys.lua", file }, {
    pty = true, width = 100, height = 30, env = { TERM = "xterm-256color" },
    on_stdout = function() end,
  })
  T.settle(600)
  vim.fn.chansend(job, ":w\r")
  local asked = T.wait(function()
    return (T.read(T.stub .. "/asked") or ""):find("This does not look like a dev/test instance", 1, true)
  end)
  T.settle() -- the dialog opens right after the question is recorded
  vim.fn.chansend(job, key)
  T.settle(700)
  vim.fn.chansend(job, "\r\27:qa!\r")
  if vim.fn.jobwait({ job }, 5000)[1] == -1 then vim.fn.jobstop(job) end
  return { asked and true or false, #T.calls("record update") }
end
eq("Enter means No", press_guard("\r"), { true, 0 })
eq("Esc means No", press_guard("\27"), { true, 0 })
eq("n means No", press_guard("n"), { true, 0 })
eq("y pushes", press_guard("y"), { true, 1 })
