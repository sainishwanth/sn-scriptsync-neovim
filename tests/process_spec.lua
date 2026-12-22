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
eq("loads and quits cleanly", { res.code, (res.stderr:gsub("checkhealth: [^\n]*", ""):gsub("%s+$", "")) }, { 0, "" })

T.fresh()
f = T.file("irmdev/global/sys_script_include/A.script.js", "a")
T.rules({ { match = "record update", delay = 500 } })
res = child({ "edit " .. f, "call setline(1, 'b')", "wq" })
eq(":wq waits for the push", #T.calls("record update"), 1)
eq(":wq pushed the new text", T.calls("record update")[1].stdin, "b")

-- not pushed: kept for the next session
T.fresh()
f = T.file("irmdev/global/sys_script_include/A.script.js", "a")
T.rules({ { match = "record update", err = { code = "E_ACL", error = "no" } } })
child({ "edit " .. f, "wq" })
T.settle()
require("nowsync.queue").restore()
local e = require("nowsync.queue").get(f)
eq("failed push comes back held", e and e.state, "held")
ok("the user is told", T.wait(function() return T.noted("earlier session") end))
