-- One documentation scene, started by render.py: nvim --clean -u scripts/screenshots/demo.lua
-- All records are made up and every snu call goes to tests/stub_snu.lua.
local repo = vim.fn.getcwd()
local base = assert(vim.env.NOWSYNC_DEMO_DIR)
local scene = assert(vim.env.NOWSYNC_DEMO_SCENE)
for _, k in ipairs({ "STATE", "CACHE", "DATA", "CONFIG" }) do
  vim.env["XDG_" .. k .. "_HOME"] = base .. "/" .. k:lower()
  vim.fn.mkdir(vim.fn.stdpath(k:lower()), "p")
end
vim.opt.rtp:prepend(repo)
vim.o.termguicolors = true
vim.o.background = "dark"
vim.o.number = true
vim.o.signcolumn = "yes"
vim.o.laststatus = 3
vim.o.showtabline = 0
vim.o.swapfile = false
vim.o.ruler = false
vim.o.showcmd = false
vim.o.fillchars = "eob: ,diff: "
vim.o.shortmess = vim.o.shortmess .. "IFW"
vim.o.statusline = " %t %m%=%{v:lua.require'nowsync'.statusline()} "

local ID, SET = ("a"):rep(32), ("c"):rep(32)
local root, stub = base .. "/ws", base .. "/stub"
vim.env.NOWSYNC_STUB_DIR = stub
local function write(p, text)
  vim.fn.mkdir(vim.fs.dirname(p), "p")
  local fd = assert(io.open(p, "wb"))
  fd:write(text)
  fd:close()
end

local mine = [[
var TicketUtils = Class.create();
TicketUtils.prototype = {
    initialize: function () {},

    // Number of open tickets assigned to a group
    countOpen: function (groupId) {
        var ga = new GlideAggregate('incident');
        ga.addActiveQuery();
        ga.addQuery('assignment_group', groupId);
        ga.addAggregate('COUNT');
        ga.query();
        return ga.next() ? Number(ga.getAggregate('COUNT')) : 0;
    },

    type: 'TicketUtils'
};
]]
local older = mine:gsub("Number%(ga.getAggregate%('COUNT'%)%)", "ga.getAggregate('COUNT')")
  :gsub("        ga.addActiveQuery%(%);\n", "")
local dir = root .. "/acmedev/global/sys_script_include/"
local file = dir .. "TicketUtils.script.js"
write(file, mine)
write(dir .. "_map.json", vim.json.encode({ TicketUtils = ID, GroupUtils = ("b"):rep(32), MailUtils = ("d"):rep(32) }))
write(dir .. "GroupUtils.script.js", "// demo\n")
write(dir .. "MailUtils.script.js", "// demo\n")
vim.fn.mkdir(root .. "/acmeuat", "p")

local function rules(set, default, instance_text)
  write(stub .. "/rules.json", vim.json.encode({
    { match = "query sys_user_preference", out = { records = { { name = "sys_update_set", value = SET } } } },
    { match = "record get sys_update_set", out = { record = { name = set, state = "in progress",
      is_default = tostring(default), ["application.name"] = "Global", ["application.scope"] = "global" } } },
    { match = "record get sys_script_include", out = { record = { script = instance_text } } },
    { match = "status", out = { running = true } },
    { match = "query syslog", out = { records = {
      { sys_created_on = "2030-01-15 10:42:07", level = "2", source = "TicketUtils", message = "Group not found: network-support" },
      { sys_created_on = "2030-01-15 10:41:55", level = "1", source = "Mail import", message = "Attachment skipped, larger than 10 MB" },
      { sys_created_on = "2030-01-15 10:41:30", level = "0", source = "Nightly cleanup", message = "Finished: 128 records checked" },
      { sys_created_on = "2030-01-15 10:40:12", level = "0", source = "TicketUtils", message = "Counted open tickets for 6 groups" },
    } } },
  }))
end

require("nowsync.util").snu_cmd = function() return { vim.v.progpath, "-l", repo .. "/tests/stub_snu.lua" } end
rules(scene == "update-set" and "Default" or "Ticket fixes", scene == "update-set", older)
vim.cmd.source(repo .. "/plugin/nowsync.lua")
require("nowsync").setup({ root = root, auto_start_bridge = false, open_on_push = false, monitor_external = false,
  log_file = stub .. "/bridge.log" })
vim.diagnostic.config({ virtual_text = true })

local function edit(text)
  vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(text:gsub("\n$", ""), "\n"))
end

local scenes = {}

function scenes.save()
  vim.cmd.edit(file)
  -- the instance still has what was pulled, so the save goes through without a question
  local known = require("nowsync.known")
  known.synced(file, nil, older, ID)
  edit(mine)
  vim.api.nvim_win_set_cursor(0, { 13, 8 })
  vim.defer_fn(function() vim.cmd("silent write") end, 1200)
end

scenes["update-set"] = function()
  vim.cmd.edit(file)
  require("nowsync.known").synced(file, nil, older, ID)
  edit(mine)
  vim.defer_fn(function() vim.cmd("silent write") end, 1200)
end

function scenes.conflict()
  vim.cmd.edit(file)
  require("nowsync.known").synced(file, nil, "// an earlier version\n", ID)
  edit(mine)
  vim.defer_fn(function() vim.cmd("silent write") end, 1200)
end

function scenes.compare()
  vim.cmd.edit(file)
  vim.defer_fn(function() vim.cmd("NowSync compare acmeuat") end, 1200)
end

function scenes.queue()
  vim.cmd.edit(file)
  local q = require("nowsync.queue")
  q.add(dir .. "GroupUtils.script.js")
  q.add(dir .. "MailUtils.script.js")
  vim.defer_fn(function() vim.cmd("NowSync queue") end, 1200)
end

function scenes.logs()
  vim.cmd.edit(file)
  vim.defer_fn(function() vim.cmd("NowSync logs") end, 1200)
end

function scenes.lint()
  local rule = root .. "/acmedev/global/sys_script/SetPriority.script.js"
  write(vim.fs.dirname(rule) .. "/_map.json", vim.json.encode({ SetPriority = ID }))
  write(rule, [[
(function executeRule(current, previous) {
    var ids = String(current.watch_list).split(',');
    for (var i = 0; i < ids.length; i++) {
        var user = new GlideRecord('sys_user');
        user.get(ids[i]);
        gs.log('Watcher: ' + user.name);
    }
    current.priority = 2;
    current.update();
})(current, previous);
]])
  vim.cmd.edit(rule)
end

vim.api.nvim_create_autocmd("VimEnter", { once = true, callback = function() vim.schedule(scenes[scene]) end })
