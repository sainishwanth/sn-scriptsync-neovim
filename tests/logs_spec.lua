local eq, ok = T.eq, T.ok
local function lines() return vim.api.nvim_buf_get_lines(0, 0, -1, false) end
local function sees(s)
  return T.wait(function() return table.concat(lines(), "\n"):find(s, 1, true) ~= nil end)
end
local function key(lhs) vim.fn.maparg(lhs, "n", false, true).callback() end

T.fresh()
vim.cmd.edit(T.file("acme/global/sys_script_include/A.script.js"))
T.file("otherdev/global/sys_script_include/B.script.js")
T.rules({ { match = "query syslog", out = { records = {
  { sys_created_on = "12:34", level = { value = "2" }, source = "worker", message = "failed\r\ntrace" },
  { sys_created_on = "12:33", level = 1, source = "job", message = "slow" },
  { level = "0", message = "ready" }, { level = 3, message = "debugging" },
} } } })
vim.cmd("NowSync logs")
ok("list loaded", sees("debugging"))
eq("bounded newest first", T.calls()[1].args, {
  "query", "syslog", "sys_created_onRELATIVEGT@minute@ago@15^ORDERBYDESCsys_created_on",
  "--fields", "sys_created_on,level,source,message", "--limit", "100", "--no-links", "--instance", "acme", "--json",
})
eq("read on production", #T.prompts, 0)
eq("read only", vim.bo.modifiable, false)
eq("first line", lines()[3], "12:34  ERROR  worker  failed")
ok("info", lines()[5]:find("INFO"))
ok("debug", lines()[6]:find("DEBUG"))
local marks = vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, { details = true })
local hl = {}
for _, m in ipairs(marks) do hl[m[2] + 1] = m[4].line_hl_group end
eq("error highlight", hl[3], "DiagnosticError")
eq("warning highlight", hl[4], "DiagnosticWarn")
local list = vim.api.nvim_get_current_buf()
vim.api.nvim_win_set_cursor(0, { 3, 0 })
key("<CR>")
eq("full message", lines(), { "failed", "trace" })
eq("message read only", vim.bo.modifiable, false)
key("q")
eq("back to list", vim.api.nvim_get_current_buf(), list)

T.rules({ { match = "query syslog", out = { records = {} } } })
vim.cmd("NowSync logs timed out source=worker since=2h level=warn limit=9")
ok("no matches", sees("No matching"))
local args = T.calls()[2].args
eq("combined filters", args[3],
  "sys_created_onRELATIVEGT@minute@ago@120^level=1^source=worker^messageLIKEtimed out^ORDERBYDESCsys_created_on")
eq("custom limit", args[7], "9")
T.rules({ { match = "query", err = { code = "E_ACL" } } })
key("r")
ok("access denied", sees("No read access to syslog (ACL)"))
eq("refresh repeats query", T.calls()[3].args, args)
T.rules({ { match = "query", err = { code = "E_BROWSER_DISCONNECTED" } } })
key("r")
ok("connection guidance", sees("/token"))
T.rules({ { match = "query", out = { records = { false } } } })
key("r")
ok("malformed response", sees("Unexpected syslog response"))
key("q")
ok("list closed", not vim.api.nvim_buf_is_valid(list))

T.fresh()
T.file("dev/global/sys_script_include/A.script.js")
for _, arg in ipairs({ "since=0m", "since=1", "since=8d", "level=bogus", "limit=-1", "limit=1001",
  "source=", "source=a^NQactive=true", "a^ORlevel=2", "source=JavaScript:foo", "javascript:foo" }) do
  T.notes = {}
  vim.cmd("NowSync logs " .. arg)
  ok("reject " .. arg, T.wait(function() return #T.notes > 0 end))
end
eq("invalid filters send nothing", #T.calls(), 0)
eq("complete after text", require("nowsync").complete("level=", "NowSync logs failed level="),
  { "level=error", "level=info", "level=warn" })
