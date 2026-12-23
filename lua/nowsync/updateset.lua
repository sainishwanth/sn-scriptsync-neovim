-- Update set contents, compared with local files or with another update set. Reads only.
local util = require("nowsync.util")
local path = require("nowsync.path")
local errors = require("nowsync.errors")
local view = require("nowsync.view")
local instance = require("nowsync.instance")
local history = require("nowsync.history")
local diff = require("nowsync.diff")
local xml = require("nowsync.xml")

local M = {}

local LIMIT = 1000

local function pick(inst, prompt, filter, cb)
  local query = (filter and filter ~= "") and ("nameLIKE" .. filter .. "^ORDERBYDESCsys_updated_on") or "ORDERBYDESCsys_updated_on"
  util.snu({ "query", "sys_update_set", query, "--fields", "sys_id,name,state,application.scope", "--limit", "200", "--no-links",
    "--instance", inst, "--json" }, {}, function(ok, data, res)
    if not ok then return errors.notify("Listing update sets", data, res) end
    local sets = data and data.records or {}
    if #sets == 0 then return util.warn("No matching update set on " .. inst .. ".") end
    vim.ui.select(sets, { prompt = prompt, format_item = function(s)
      return ("%s  [%s, %s]"):format(s.name, s["application.scope"] or "?", s.state or "?")
    end }, function(s) if s and path.valid_id(s.sys_id) then cb(s) end end)
  end)
end

--- cb(rows, truncated); a record can only be in a set once, newest first in case it is not
local function contents(inst, set, cb)
  util.snu({ "query", "sys_update_xml", "update_set=" .. set.sys_id .. "^ORDERBYDESCsys_updated_on", "--fields",
    "sys_id,name,type,target_name,action,sys_updated_on,sys_updated_by", "--limit", tostring(LIMIT), "--no-links",
    "--instance", inst, "--json" }, {}, function(ok, data, res)
    if not ok then return errors.notify("Reading the update set", data, res) end
    local rows, seen = {}, {}
    for _, r in ipairs(data and data.records or {}) do
      if type(r.name) == "string" and not seen[r.name] then
        seen[r.name] = true
        r.tbl, r.rec = r.name:match("^(.+)_(%x+)$")
        if r.rec and #r.rec ~= 32 then r.tbl, r.rec = nil, nil end
        table.insert(rows, r)
      end
    end
    cb(rows, data and data.more)
  end)
end

local function row_text(r) return ("%-14s %-24s %s"):format(r.action or "", r.type or r.tbl or "", r.target_name or r.name) end

local function by_type(rows)
  table.sort(rows, function(a, b)
    local x, y = (a.type or "") .. (a.target_name or a.name), (b.type or "") .. (b.target_name or b.name)
    return x < y
  end)
  return rows
end

--- Diff one update against the local files of its record.
local function compare_local(inst, set, r)
  if not r.rec then return util.warn("This update is not a record with a sys_id; open it in the browser with o.") end
  local _, files = require("nowsync.scope").find_local(inst, r.tbl, r.rec)
  if not files then return util.warn("No local copy of this record. Press p to pull it first.") end
  history.require_pro(inst, function()
    history.payload(inst, "sys_update_xml", r.sys_id, function(p, err)
      local fields, perr
      if p then fields, perr = xml.record_fields(p, r.tbl, r.rec) end
      if not fields then return util.warn(err or perr) end
      local n, missing = 0, {}
      for _, f in ipairs(files) do
        local field = path.parse(f).field
        local text = fields[field]
        if type(text) ~= "string" then
          table.insert(missing, field)
        elseif text:gsub("\r\n", "\n") ~= (util.read_file(f) or ""):gsub("\r\n", "\n") then
          n = n + 1
          diff.open(f, text, set.name)
        end
      end
      if #missing > 0 then
        util.warn(("Not compared, because this update does not contain: %s.%s Press o to open it in the browser."):format(
          table.concat(missing, ", "), n == 0 and #missing < #files and " The other local files match." or ""))
      elseif n == 0 then
        util.notify("The local files match this update.")
      end
    end)
  end)
end

--- Diff the same record as captured in two update sets.
local function compare_sets(inst, a, b, ra, rb)
  history.require_pro(inst, function()
    history.payload(inst, "sys_update_xml", ra.sys_id, function(pa, ea)
      history.payload(inst, "sys_update_xml", rb.sys_id, function(pb, eb)
        if not pa or not pb then return util.warn(ea or eb) end
        local fa = ra.rec and xml.record_fields(pa, ra.tbl, ra.rec)
        local fb = rb.rec and xml.record_fields(pb, rb.tbl, rb.rec)
        if not fa or not fb then
          if pa == pb then return util.notify("Both sets hold the same update.") end
          return diff.texts(pa, pb, a.name, b.name, "xml")
        end
        local names = {}
        for k in pairs(vim.tbl_extend("keep", {}, fa, fb)) do
          local va, vb = fa[k] or "", fb[k] or ""
          if not k:match("^sys_") and va:gsub("\r\n", "\n") ~= vb:gsub("\r\n", "\n") then table.insert(names, k) end
        end
        table.sort(names)
        if #names == 0 then return util.notify("Both sets hold the same field values.") end
        local function show(k) if k then diff.texts(fa[k] or "", fb[k] or "", a.name .. " " .. k, b.name .. " " .. k) end end
        if #names == 1 then return show(names[1]) end
        vim.ui.select(names, { prompt = "Fields that differ" }, show)
      end)
    end)
  end)
end

local function pull_key(inst)
  return { function(it)
    if it and it.row.rec then require("nowsync.scope").open_field(inst, it.row.tbl, it.row.rec) end
  end, "pull / open the record" }
end

local function browser_key(inst)
  return { function(it)
    if it then vim.ui.open(("%s/sys_update_xml.do?sys_id=%s"):format(instance.url(inst), it.row.sys_id)) end
  end, "open the update in the browser" }
end

--- :NowSync updateset [name]
function M.open(filter)
  if filter and filter:find("^", 1, true) then return util.warn("The name can't contain ^.") end
  instance.require(function(inst)
    pick(inst, "Update set", filter, function(set)
      contents(inst, set, function(rows, more)
        view.open("updateset", {
          render = function(add)
            add(("%s on %s: %d updates"):format(set.name, inst, #rows), nil, "Title")
            view.hint(add, "<CR> compare with local files  p pull  o browser")
            if more then add("Only the newest " .. LIMIT .. " updates are listed.", nil, "DiagnosticWarn") end
            for _, r in ipairs(by_type(rows)) do
              local has = r.rec and require("nowsync.scope").find_local(inst, r.tbl, r.rec)
              add((has and "* " or "  ") .. row_text(r), { row = r })
            end
            add("* = has a local copy", nil, "Comment")
          end,
          keys = {
            ["<CR>"] = { function(it) if it then compare_local(inst, set, it.row) end end, "compare with the local files (Pro)" },
            p = pull_key(inst),
            o = browser_key(inst),
          },
        })
      end)
    end)
  end)
end

--- :NowSync updateset! - compare two update sets
function M.compare()
  instance.require(function(inst)
    pick(inst, "First update set", nil, function(a)
      pick(inst, "Second update set", nil, function(b)
        if a.sys_id == b.sys_id then return util.warn("Choose two different update sets.") end
        contents(inst, a, function(ra, ma)
          contents(inst, b, function(rb, mb)
            local index = {}
            for _, r in ipairs(rb) do index[r.name] = r end
            local both, only_a, only_b = {}, {}, {}
            for _, r in ipairs(ra) do
              if index[r.name] then
                r.other = index[r.name]
                index[r.name] = nil
                table.insert(both, r)
              else
                table.insert(only_a, r)
              end
            end
            for _, r in pairs(index) do table.insert(only_b, r) end
            view.open("updateset-compare", {
              render = function(add)
                add(("%s  <->  %s on %s"):format(a.name, b.name, inst), nil, "Title")
                view.hint(add, "<CR> compare  p pull  o browser")
                if ma or mb then add("Only the newest " .. LIMIT .. " updates of each set are listed.", nil, "DiagnosticWarn") end
                for _, s in ipairs({ { "In both", both }, { "Only in " .. a.name, only_a }, { "Only in " .. b.name, only_b } }) do
                  add(("%s (%d)"):format(s[1], #s[2]), nil, "Directory")
                  for _, r in ipairs(by_type(s[2])) do add("  " .. row_text(r), { row = r }) end
                end
              end,
              keys = {
                ["<CR>"] = { function(it)
                  if not it then return end
                  if not it.row.other then return util.warn("This record is in one of the sets only.") end
                  compare_sets(inst, a, b, it.row, it.row.other)
                end, "compare the two versions (Pro)" },
                p = pull_key(inst),
                o = browser_key(inst),
              },
            })
          end)
        end)
      end)
    end)
  end)
end

return M
