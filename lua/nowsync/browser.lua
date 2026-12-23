-- The ServiceNow tab in the browser: read the open form, pull its record, set fields, press buttons,
-- go to a page, and keep a preview tab up to date. Always limited to tabs of the chosen instance.
local util = require("nowsync.util")
local path = require("nowsync.path")
local errors = require("nowsync.errors")
local guard = require("nowsync.guard")
local view = require("nowsync.view")
local instance = require("nowsync.instance")

local M = {}

local previews = {} -- "<instance>|<table>|<sys_id>" -> { tab, url }

local function call(inst, args, cb)
  vim.list_extend(args, { "--instance", inst, "--json" })
  util.snu(args, {}, cb)
end

--- Without a pattern snu would take a tab of any instance.
local function on_tab(inst, args) return vim.list_extend(args, { "--url", instance.url(inst) .. "/*" }) end

local function read_form(inst, cb)
  call(inst, on_tab(inst, { "browser", "form" }), function(ok, data, res)
    if not ok then
      if data and data.code == "E_NO_FORM" then return util.warn("No form is open in the " .. inst .. " tab.") end
      return errors.notify("Reading the form", data, res)
    end
    local f = type(data) == "table" and data or {}
    f.sys_id = f.sysId or f.sys_id -- the snu bridge passes on the helper's name, the extension renames it
    cb(f)
  end)
end

local function is_table(t) return type(t) == "string" and t:match("^[%w_]+$") ~= nil end

--- "incident INC1 (<sys_id>)", or nil when the reply doesn't say which record is open.
local function describe(f)
  if not is_table(f.table) then return nil end
  if f.isNewRecord then return "a new " .. f.table end
  if not path.valid_id(f.sys_id) then return nil end
  for _, n in ipairs({ "number", "name" }) do
    local v = type(f.fields) == "table" and f.fields[n]
    if type(v) == "table" then v = v.value end
    if type(v) == "string" and v ~= "" then return ("%s %s (%s)"):format(f.table, v, f.sys_id) end
  end
  return f.table .. " " .. f.sys_id
end

--- Pull the record that is open in the browser.
function M.grab()
  instance.require(function(inst)
    read_form(inst, function(f)
      if f.isNewRecord or not path.valid_id(f.sys_id) or type(f.table) ~= "string" or not f.table:match("^[%w_]+$") then
        return util.warn("The open form has no saved record.")
      end
      require("nowsync.scope").open_field(inst, f.table, f.sys_id)
    end)
  end)
end

--- Name the open record, ask, then act on the tab it was read from. what reads like "Press save in".
local function change(inst, what, args, cb)
  read_form(inst, function(f)
    local record = describe(f)
    if not record then return util.warn("The tab did not say which record is open; nothing was sent.") end
    what = what .. " " .. record
    if not guard.confirm(inst, what, { always = true, on = true, detail = "This works on the form that is open in the browser." }) then
      return util.warn("Not sent.")
    end
    on_tab(inst, args)
    if tonumber(f.tabId) then vim.list_extend(args, { "--tab", tostring(f.tabId) }) end
    vim.list_extend(args, { "--instance", inst, "--json" })
    errors.run_reviewed(what, args, {}, function(ok, data, res)
      if not ok then return errors.notify(what, data, res, { write = true }) end
      if cb then cb(data) end
    end)
  end)
end

function M.set(field, value)
  if not field or not field:match("^[%w_%.]+$") or value == nil then return util.warn("Usage: :NowSync form set <field> <value>") end
  if vim.startswith(value, "-") then return util.warn("snu can't take a value that starts with '-'.") end
  instance.require(function(inst)
    change(inst, ("Set %s to '%s' in"):format(field, value), { "browser", "set", field, value }, function()
      util.notify(field .. " is set in the form. It is not saved until you save the form.")
    end)
  end)
end

function M.action(name)
  if not name or not name:match("^%w[%w_]*$") then return util.warn("Usage: :NowSync form action <name>, e.g. sysverb_update") end
  instance.require(function(inst)
    -- snu would answer the page's "are you sure" dialogs with yes
    change(inst, "Press " .. name .. " in", { "browser", "action", name, "--no-suppress-dialogs" },
      function() util.notify("Pressed " .. name .. ".") end)
  end)
end

function M.form()
  instance.require(function(inst)
    read_form(inst, function(f)
      local fields = type(f.fields) == "table" and f.fields or {}
      local names = vim.tbl_keys(fields)
      table.sort(names)
      view.open("form", {
        render = function(add)
          add(("%s %s on %s"):format(f.table or "?", f.isNewRecord and "(new)" or f.sys_id or "", inst), nil, "Title")
          view.hint(add, "<CR> set value  p pull  R read again")
          for _, n in ipairs(names) do
            local v = type(fields[n]) == "table" and fields[n] or { value = fields[n] }
            local value = tostring(v.value or "")
            local shown = v.displayValue and v.displayValue ~= value and ("%s (%s)"):format(v.displayValue, value) or value
            add(("%-32s %s%s"):format(n, shown:gsub("%s*\n.*", " ..."), v.mandatory and "   *" or ""), { name = n, value = value })
          end
        end,
        keys = {
          ["<CR>"] = { function(it)
            if not it then return end
            vim.ui.input({ prompt = it.name .. ": ", default = it.value }, function(v)
              if v and v ~= it.value then M.set(it.name, v) end
            end)
          end, "set the value in the open form" },
          p = { function()
            if path.valid_id(f.sys_id) and not f.isNewRecord then require("nowsync.scope").open_field(inst, f.table, f.sys_id) end
          end, "pull / open the script files" },
          R = { function() M.form() end, "read the form again" },
        },
      })
      vim.b.nowsync_instance = inst
    end)
  end)
end

--- :NowSync form [set <field> <value> | action <name>]
function M.command(args)
  if args[1] == "set" then return M.set(args[2], #args > 2 and table.concat(args, " ", 3) or nil) end
  if args[1] == "action" then return M.action(args[2]) end
  if args[1] then return util.warn("Usage: :NowSync form [set <field> <value> | action <name>]") end
  M.form()
end

-- pages --------------------------------------------------------------------------------------------

--- Load a page of the instance; any other address is refused. opts: { tab = id, quiet }. cb(ok, data)
local function navigate(inst, url, opts, cb)
  if not vim.startswith(url .. "/", instance.url(inst) .. "/") then
    util.warn("That address is not on " .. inst .. ".")
    return cb and cb(false)
  end
  local args = { "browser", "nav", url }
  -- an unsaved form is never thrown away: snu would do that by default
  if opts.tab then vim.list_extend(args, { "--tab", tostring(opts.tab), "--no-discard-unsaved" }) else
    vim.list_extend(args, { "--new-tab", "--focus" }) end
  call(inst, args, function(ok, data, res)
    if not ok and not opts.quiet then errors.notify("Opening the page", data, res) end
    if cb then cb(ok, data) end
  end)
end

--- :NowSync go <address or path>: a new tab in the connected browser.
function M.go(where)
  if not where or where == "" then return util.warn("Usage: :NowSync go <address, or a path such as incident.do?sys_id=-1>") end
  instance.require(function(inst)
    navigate(inst, where:match("^https?://") and where or instance.url(inst) .. "/" .. where:gsub("^/+", ""), {})
  end)
end

--- Addresses that show the record as users see it. cb(list)
function M.served(info, sys_id, cb)
  local base = instance.url(info.instance)
  local list = {}
  for line in (util.read_file(vim.fs.dirname(info.map) .. "/" .. info.name .. "/_test_urls.txt") or ""):gmatch("[^\r\n]+") do
    line = vim.trim(line)
    if line:match("^/") then line = base .. line end
    if line:match("^https?://") then table.insert(list, line) end
  end
  if #list > 0 or not sys_id then return cb(list) end
  local function field(name, make)
    util.snu({ "record", "get", info.table, sys_id, "--fields", name, "--instance", info.instance, "--json" }, {}, function(ok, data, res)
      if not ok then return errors.notify("Reading the page name", data, res) end
      local v = type(data) == "table" and type(data.record) == "table" and data.record[name]
      if type(v) == "table" then v = v.value end
      cb(type(v) == "string" and v ~= "" and { base .. make(v) } or {})
    end)
  end
  if info.table == "sp_widget" then return cb({ base .. "/$sp.do?id=sp-preview&sys_id=" .. sys_id }) end
  if info.table == "sp_page" then return field("id", function(id) return "/sp?id=" .. vim.uri_encode(id) end) end
  if info.table == "sys_ui_page" then
    return field("name", function(name)
      local prefix = info.scope ~= "global" and info.scope .. "_" or ""
      if vim.startswith(name, prefix) then prefix = "" end
      return "/" .. vim.uri_encode(prefix .. name) .. ".do"
    end)
  end
  cb({})
end

--- :NowSync preview opens the page. preview! opens it in a tab nowsync remembers and reloads after a push.
function M.preview(live)
  local file = vim.api.nvim_buf_get_name(0)
  local info = path.parse(file)
  if not info then return util.warn("Not a synced file.") end
  local sys_id = path.sys_id(info)
  M.served(info, sys_id, function(urls)
    if #urls == 0 then return util.warn("No page is known for this record. Add addresses to _test_urls.txt next to a widget's files.") end
    local function open(url)
      if not url then return end
      if not live or not sys_id then return vim.ui.open(url) end
      navigate(info.instance, url, {}, function(ok, data)
        local tab = ok and type(data) == "table" and tonumber(data.tabId)
        if not tab then return end
        previews[table.concat({ info.instance, info.table, sys_id }, "|")] = { tab = tab, url = url }
        util.notify("Preview opened. That tab reloads after each push of this record.")
      end)
    end
    if #urls == 1 then return open(urls[1]) end
    vim.ui.select(urls, { prompt = "Preview" }, open)
  end)
end

--- Called by the queue after a confirmed push.
function M.pushed(info, sys_id, file)
  if not next(previews) then return end
  local inst, tbl = info.instance, info.table
  if tbl == "sp_ng_template" and info.sys_id then -- shown by the widget it belongs to
    local widget = file:sub(#vim.fs.dirname(info.map) + 2):match("^[^/]+")
    tbl, sys_id = "sp_widget", (util.read_json(info.map) or {})[widget]
  end
  local key = table.concat({ inst, tbl, sys_id or "" }, "|")
  local p = previews[key]
  if not p then return end
  navigate(inst, p.url, { tab = p.tab, quiet = true }, function(ok)
    if ok then return end
    previews[key] = nil
    util.warn("The preview tab could not be reloaded and is forgotten; :NowSync preview! opens a new one.")
  end)
end

function M.teardown() previews = {} end

return M
