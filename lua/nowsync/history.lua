-- Record history (saved versions and customer updates) and comparison with the local file. Reads only.
-- Choosing a baseline and comparing all fields are SN Utils Pro features in the VS Code extension, so
-- they ask the helper for the licence here too.
local util = require("nowsync.util")
local path = require("nowsync.path")
local errors = require("nowsync.errors")
local view = require("nowsync.view")
local instance = require("nowsync.instance")
local diff = require("nowsync.diff")

local M = {}

local pro = {} -- instance -> true
local MAX_FETCH = 40

local function same(a, b) return a:gsub("\r\n", "\n") == b:gsub("\r\n", "\n") end

--- cb() only when the connected helper has a Pro or Trial licence.
function M.require_pro(inst, cb)
  if pro[inst] then return cb() end
  util.snu({ "context", "--instance", inst, "--json" }, {}, function(ok, data, res)
    if not ok then return errors.notify("Licence check", data, res) end
    if type(data) == "table" and type(data.helper) == "table" and data.helper.proFeatures == true then
      pro[inst] = true
      return cb()
    end
    util.warn("Choosing a version to compare needs SN Utils Pro or Trial. Comparing with the recommended version does not.")
  end)
end

--- Always reads from the instance: entries of an open update set are rewritten in place.
--- cb(payload|nil, message|nil)
function M.payload(inst, tbl, id, cb)
  if not path.valid_id(id) then return cb(nil, "bad id") end
  util.snu({ "record", "get", tbl, id, "--fields", "payload", "--instance", inst, "--json" }, {}, function(ok, data, res)
    if not ok then return cb(nil, errors.describe(data, res).text) end
    local p = data and type(data.record) == "table" and data.record.payload
    if type(p) ~= "string" or p == "" then return cb(nil, "the payload can't be read") end
    cb(p)
  end)
end

local function stamp(v)
  return type(v) == "string" and v:match("^%d%d%d%d%-%d%d%-%d%d %d%d:%d%d:%d%d$") or nil
end

local function ref(v)
  if type(v) == "table" then v = v.value end
  return type(v) == "string" and v ~= "" and v or nil
end

--- cb({ entries, notes, update_name })
function M.collect(info, sys_id, cb)
  local inst = info.instance
  local base = instance.url(inst)
  util.snu({ "record", "get", info.table, sys_id, "--fields", "sys_update_name", "--instance", inst, "--json" }, {},
    function(ok, data)
      local un = ok and data and type(data.record) == "table" and data.record.sys_update_name
      if type(un) ~= "string" or un == "" or un:find("^", 1, true) then un = info.table .. "_" .. sys_id end
      local out = { entries = {}, notes = {}, update_name = un }
      local left = 2
      local function done()
        left = left - 1
        if left > 0 then return end
        table.sort(out.entries, function(a, b)
          if a.current ~= b.current then return a.current end
          if a.date ~= b.date then return (a.date or "") > (b.date or "") end
          return a.id < b.id
        end)
        cb(out)
      end
      local function list(tbl, what, fields, make)
        util.snu({ "query", tbl, "name=" .. un .. "^ORDERBYDESCsys_updated_on^ORDERBYDESCsys_id", "--fields", fields,
          "--limit", "100", "--no-links", "--instance", inst, "--json" }, {}, function(ok2, d, res)
          if not ok2 then
            table.insert(out.notes, what .. " can't be read: " .. errors.describe(d, res).text)
          else
            for _, r in ipairs(d and d.records or {}) do
              local e = path.valid_id(r.sys_id) and make(r)
              if e then
                e.table, e.id, e.author = tbl, r.sys_id, r.sys_updated_by or "?"
                e.current = e.current or false
                table.insert(out.entries, e)
              end
            end
            if d and d.more then table.insert(out.notes, what .. ": only the newest 100 are listed") end
          end
          done()
        end)
      end
      list("sys_update_xml", "Customer updates", "sys_id,update_set,update_set.name,update_set.state,remote_update_set,"
        .. "remote_update_set.name,remote_update_set.state,sys_updated_on,sys_updated_by", function(r)
          local loc, rem = ref(r.update_set), ref(r.remote_update_set)
          return {
            label = r["update_set.name"] or r["remote_update_set.name"] or "(no update set)",
            state = r["update_set.state"] or r["remote_update_set.state"] or "",
            date = stamp(r.sys_updated_on),
            completed = loc ~= nil and r["update_set.state"] == "complete",
            url = loc and ("%s/sys_update_set.do?sys_id=%s"):format(base, loc)
              or rem and ("%s/sys_remote_update_set.do?sys_id=%s"):format(base, rem) or M.list_url(base, "sys_update_xml", un),
          }
        end)
      list("sys_update_version", "Saved versions", "sys_id,source,source_table,state,sys_created_on,sys_updated_on,sys_updated_by",
        function(r)
          return {
            label = "Version" .. (ref(r.source_table) and " (" .. ref(r.source_table) .. ")" or ""),
            state = r.state or "",
            date = stamp(r.sys_created_on),
            current = r.state == "current",
            url = ("%s/sys_update_version.do?sys_id=%s"):format(base, r.sys_id),
          }
        end)
    end)
end

function M.list_url(base, tbl, un)
  return ("%s/%s_list.do?sysparm_query=%s"):format(base, tbl, vim.uri_encode("name=" .. un))
end

--- Field text of a history entry. cb(text|nil, message|nil)
--- The payload is kept on the entry, so it lives as long as the listing it belongs to.
function M.field_text(info, sys_id, entry, field, cb)
  local function use(p, err)
    if not p then return cb(nil, err) end
    entry.payload = p
    local fields, perr = require("nowsync.xml").record_fields(p, info.table, sys_id)
    if not fields then return cb(nil, perr) end
    if type(fields[field]) ~= "string" then return cb(nil, "this version has no readable " .. field) end
    cb(fields[field])
  end
  if entry.payload then return use(entry.payload) end
  M.payload(info.instance, entry.table, entry.id, use)
end

--- The first entry whose text differs: completed update sets, then saved versions, then everything.
--- cb(entry|nil, text, reason)
function M.recommend(info, sys_id, entries, text, cb)
  local order, seen = {}, {}
  local function take(reason, keep)
    for _, e in ipairs(entries) do
      if not seen[e] and keep(e) then
        seen[e] = true
        table.insert(order, { e, reason })
      end
    end
  end
  take("newest completed update set that differs", function(e) return e.completed end)
  take("newest saved version that differs", function(e) return e.table == "sys_update_version" end)
  take("newest entry that differs", function() return true end)
  local i = 0
  local function step()
    i = i + 1
    local c = order[i]
    if not c or i > MAX_FETCH then return cb(nil) end
    M.field_text(info, sys_id, c[1], info.field, function(t)
      if t and not same(t, text) then return cb(c[1], t, c[2]) end
      step()
    end)
  end
  step()
end

local function buffer_text(file)
  local b = util.buf_for(file)
  if not b then return util.read_file(file) or "" end
  return table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, false), "\n") .. (vim.bo[b].endofline and "\n" or "")
end

local function entry_label(e) return ("%s %s"):format(e.label, e.date or "no date") end

local function context(file)
  local info, id = require("nowsync.sync").record(file)
  if info and path.is_variable(info) then
    util.warn("Flow variables have no history of their own.")
    return nil
  end
  return info, id
end

--- :NowSync compare - against the recommended baseline.
function M.compare(file, entries)
  local info, id = context(file)
  if not info then return end
  local function go(list)
    M.recommend(info, id, list, buffer_text(file), function(e, text, reason)
      if not e then return util.notify("No readable earlier version differs from this file. See :NowSync history") end
      diff.open(file, text, entry_label(e), { url = e.url })
      util.notify("Compared with " .. entry_label(e) .. ": " .. reason .. ".")
    end)
  end
  if entries then return go(entries) end
  M.collect(info, id, function(h)
    for _, n in ipairs(h.notes) do util.warn(n) end
    go(h.entries)
  end)
end

--- Compare with a chosen entry; all = every local field file of the record.
function M.compare_entry(file, entry, all)
  local info, id = context(file)
  if not info then return end
  M.require_pro(info.instance, function()
    local files = { file }
    if all then
      local _, list = require("nowsync.scope").find_local(info.instance, info.table, id)
      files = list or files
    end
    local equal = {}
    local function step(i)
      local f = files[i]
      if not f then
        if #equal > 0 then util.notify("No difference: " .. table.concat(equal, ", ")) end
        return
      end
      local fi = path.parse(f)
      M.field_text(info, id, entry, fi.field, function(text, err)
        if not text then
          util.warn(fi.field .. ": " .. err)
        elseif same(text, buffer_text(f)) then
          table.insert(equal, fi.field)
        else
          diff.open(f, text, entry_label(entry), { url = entry.url })
        end
        step(i + 1)
      end)
    end
    step(1)
  end)
end

--- :NowSync history
function M.open(file)
  local info, id = context(file)
  if not info then return end
  util.notify("Reading the history of " .. path.label(info) .. " ...")
  M.collect(info, id, function(h)
    M.recommend(info, id, h.entries, buffer_text(file), function(best, _, reason)
      local base = instance.url(info.instance)
      view.open("history", {
        render = function(add)
          add(("%s on %s"):format(path.label(info), info.instance), nil, "Title")
          view.hint(add, "r compare recommended  <CR> compare  a all fields  o source")
          add(best and ("Recommended: %s, %s"):format(entry_label(best), reason) or "No earlier version differs from the file.")
          add("An entry shows what was captured, not that the update set was applied. Dates are UTC.", nil, "Comment")
          for _, n in ipairs(h.notes) do add(n, nil, "DiagnosticWarn") end
          if #h.entries == 0 then add("No history found.") end
          for _, e in ipairs(h.entries) do
            add(("%s %-19s  %-12s %-20s %s"):format(e == best and "*" or " ", e.date or "no date", e.state, e.author, e.label), e,
              e.current and "DiagnosticOk" or nil)
          end
        end,
        keys = {
          r = { function() M.compare(file, h.entries) end, "compare with the recommended version" },
          ["<CR>"] = { function(e) if e then M.compare_entry(file, e) end end, "compare with this version (Pro)" },
          a = { function(e) if e then M.compare_entry(file, e, true) end end, "compare all local fields (Pro)" },
          o = { function(e) if e then vim.ui.open(e.url) end end, "open the update set / version" },
          V = { function() vim.ui.open(M.list_url(base, "sys_update_version", h.update_name)) end, "open the version list" },
          U = { function() vim.ui.open(M.list_url(base, "sys_update_xml", h.update_name)) end, "open the customer update list" },
          R = { function() M.open(file) end, "read again" },
        },
      })
    end)
  end)
end

--- Open the update set or version a diff buffer came from.
function M.source()
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local url = vim.b[vim.api.nvim_win_get_buf(w)].nowsync_source_url
    if url then return vim.ui.open(url) end
  end
  util.warn("No history comparison in this tab.")
end

return M
