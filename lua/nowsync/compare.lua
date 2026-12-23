local api = vim.api
local util = require("nowsync.util")
local path = require("nowsync.path")
local instance = require("nowsync.instance")
local lookup = require("nowsync.compare_lookup")
local errors = require("nowsync.errors")

local M = {}
local sides = {}
local state = vim.fs.joinpath(vim.fn.stdpath("state"), "nowsync", "compare-with")

local function valid(name)
  return #name <= 63 and name:match("^%w[%w%-]*$") and not name:match("%-$")
end

function M.targets()
  local names = instance.known()
  local last = util.read_file(state)
  if last and not vim.tbl_contains(names, last) then table.insert(names, last) end
  local own = (instance.current() or ""):lower()
  return vim.tbl_filter(function(name) return valid(name) and name:lower() ~= own end, names)
end

local function banner(win, group, text)
  vim.wo[win][0].winbar = "%#NowSyncCompare" .. group .. "# " .. text:gsub("%%", "%%%%") .. " "
end

local function mode(s, edit)
  local bo = vim.bo[s.buf]
  s.edit = edit
  bo.readonly, bo.modifiable = not edit, edit
  bo.bufhidden = edit and "" or "wipe"
  local name = s.info.instance
  local text = name:upper() .. "  " .. (edit and "EDITABLE: :w writes to " .. name or "read-only")
  if s.id ~= s.original then text = text .. "  DIFFERENT RECORD " .. s.id end
  for _, win in ipairs(vim.fn.win_findbuf(s.buf)) do
    banner(win, edit and "Editable" or "Remote", text)
  end
end

local function replace(s, value)
  s.base = value
  local bo = vim.bo[s.buf]
  bo.modifiable = true
  bo.fixendofline = false
  bo.endofline = value:sub(-1) == "\n"
  local dos = value:find("\r\n") and not value:gsub("\r\n", ""):find("\n")
  bo.fileformat = dos and "dos" or "unix"
  local lines = (dos and value:gsub("\r\n", "\n") or value):gsub("\n$", "")
  api.nvim_buf_set_lines(s.buf, 0, -1, false, vim.split(lines, "\n"))
  bo.modified = false
  if value == "" then util.notify(s.info.instance .. ": empty field") end
end

local function content(buf)
  local bo = vim.bo[buf]
  local sep = bo.fileformat == "dos" and "\r\n" or "\n"
  return table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), sep) .. (bo.endofline and sep or "")
end

local function write(s)
  if not s.edit then return util.warn("Comparison is read-only.") end
  if s.busy then return util.warn("Still waiting for the comparison write.") end
  local info, buf = s.info, s.buf
  local what = "Write " .. path.label(info) .. " (" .. s.id .. ")"
  local text = content(buf)
  if not require("nowsync.guard").confirm(info.instance, what, { always = true }) then return end
  s.busy = true
  lookup.read(info, s.id, function(value)
    s.busy = false
    if not value or not api.nvim_buf_is_loaded(buf) or not s.edit then return end
    if value:gsub("\r\n", "\n") ~= s.base:gsub("\r\n", "\n") then
      -- A list, not a single-key confirm(): this can appear while the user is typing.
      vim.ui.select({ "Keep edits", "Reload" }, { prompt = what .. " stopped: changed on " .. info.instance
        .. ". Discard edits and reload?" }, function(choice)
        if choice == "Reload" and api.nvim_buf_is_loaded(buf) then replace(s, value) end
      end)
      return
    end
    s.busy = true
    local args = { "record", "update", info.table, s.id, info.field, "--instance", info.instance, "--json" }
    local opts = { cwd = require("nowsync.config").options.root, stdin = text }
    errors.run_reviewed(what, args, opts, function(ok, data, res)
      s.busy = false
      local label = what .. " to " .. info.instance
      if not ok then
        errors.notify(label, data, res, { write = true })
        lookup.connect(info, s.id, data, res)
        return
      end
      local result = require("nowsync.queue").verify(data, { { info = info, sent = { content = text } } })
      if result.state ~= "ok" then
        return util.warn(label .. " not confirmed: " .. result.text .. ". Check the record before writing again.")
      end
      s.base = text
      if api.nvim_buf_is_loaded(buf) then vim.bo[buf].modified = content(buf) ~= text end
      util.notify("Pushed " .. path.label(info) .. " -> " .. info.instance .. result.text)
    end)
  end)
end

function M.toggle()
  local s = sides[api.nvim_get_current_buf()]
  if not s then
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
      s = sides[api.nvim_win_get_buf(win)]
      if s then break end
    end
  end
  if not s then return util.warn("Open a comparison with :NowSync compare <instance> first.") end
  if s.busy then return util.warn("Still waiting for the comparison write.") end
  if s.edit and vim.bo[s.buf].modified then
    if vim.fn.confirm("Discard unsaved edits on " .. s.info.instance .. "?", "&No\n&Discard", 1) ~= 2 then return end
    replace(s, s.base)
  end
  mode(s, not s.edit)
end

local function show(s, value, edit)
  if not api.nvim_buf_is_loaded(s.source) or api.nvim_buf_get_name(s.source) ~= s.file then return end
  local info = s.info
  s.buf = require("nowsync.diff").open(s.file, value, info.instance,
    { buf = s.source, url = instance.record_url(info, s.id) })
  local win = api.nvim_get_current_win()
  local other = vim.fn.bufwinid(s.buf)
  local old, remote = vim.wo[win][0].winbar, vim.wo[other][0].winbar
  for group, link in pairs({ Local = "Title", Remote = "Comment", Editable = "WarningMsg" }) do
    api.nvim_set_hl(0, "NowSyncCompare" .. group, { default = true, link = link })
  end
  banner(win, "Local", s.own:upper() .. "  " .. path.label(info))
  sides[s.buf] = s
  vim.bo[s.buf].buftype = "acwrite"
  replace(s, value)
  mode(s, edit)
  api.nvim_create_autocmd("BufWriteCmd", { buffer = s.buf, callback = function(ev)
    if ev.match ~= api.nvim_buf_get_name(s.buf) then return util.warn("Use :w without a file name.") end
    write(s)
  end })
  api.nvim_create_autocmd("BufWinEnter", { buffer = s.buf, callback = function() mode(s, s.edit) end })
  local closed = api.nvim_create_autocmd("WinClosed", { pattern = tostring(win), once = true, callback = function()
    if api.nvim_win_is_valid(other) and api.nvim_win_get_buf(other) == s.buf then vim.wo[other][0].winbar = remote end
  end })
  api.nvim_create_autocmd("BufWinLeave", { buffer = s.buf, once = true, callback = function()
    pcall(api.nvim_del_autocmd, closed)
    if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == s.source then vim.wo[win][0].winbar = old end
  end })
  api.nvim_create_autocmd("BufWipeout", { buffer = s.buf, callback = function() sides[s.buf] = nil end })
  if not util.write_file(state, info.instance, true) then util.warn("Could not remember " .. info.instance) end
end

function M.open(args, edit)
  if #args > 1 then return util.warn("Usage: :NowSync compare[!] <instance>") end
  local file = api.nvim_buf_get_name(0)
  local info, id = require("nowsync.sync").record(file)
  if not info then return end
  if not info.table:match("^[%w_]+$") or not info.field:match("^[%w_]+$") then
    return util.warn("Unsupported table or field.")
  end
  local s = { info = info, original = id, own = info.instance, source = api.nvim_get_current_buf(), file = file }
  local function start(name)
    if not name then return end
    if not valid(name) then return util.warn("Invalid instance name. Use the prefix before .service-now.com.") end
    if name:lower() == s.own:lower() then return util.warn("Choose a different instance from " .. s.own) end
    info.instance = name:lower()
    lookup.read(info, id, function(value, chosen)
      if not value then return end
      s.id = chosen
      show(s, value, edit)
    end, true)
  end
  local last = util.read_file(state)
  local name = args[1] or (last ~= s.own:lower() and last or nil)
  if name then return start(name) end
  vim.ui.input({ prompt = "Compare with instance: " }, start)
end

return M
