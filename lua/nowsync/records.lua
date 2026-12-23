-- Records that are not script files: query, show, edit, create, delete, batches, attachments, and the
-- building blocks of an application (app, table, column). Every write asks first, on every instance.
local util = require("nowsync.util")
local path = require("nowsync.path")
local errors = require("nowsync.errors")
local guard = require("nowsync.guard")
local view = require("nowsync.view")
local form = require("nowsync.form")
local instance = require("nowsync.instance")

local M = {}

local function cfg() return require("nowsync.config").options end
local function is_table(t) return type(t) == "string" and t:match("^[%w_]+$") ~= nil end

--- Run a read. cb(data) only on success, failed() otherwise.
local function read(what, inst, args, cb, failed)
  args = vim.list_extend(vim.deepcopy(args), { "--instance", inst, "--json" })
  util.snu(args, { cwd = cfg().root }, function(ok, data, res)
    if not ok then
      errors.notify(what, data, res)
      return failed and failed()
    end
    cb(type(data) == "table" and data or {})
  end)
end

local unconfirmed = {} -- instance and action -> attempt, for writes that have no buffer to keep it

--- Ask, then run a write. cb(ok, data). what reads like "Create a record in incident".
--- opts: { detail, stdin, attempt = table that lives as long as the user can send the same thing again }
local function write(inst, what, args, opts, cb)
  local key = inst .. "\n" .. what
  local attempt = opts.attempt or unconfirmed[key] or {}
  local detail = opts.detail
  if attempt.unconfirmed then
    detail = "The last attempt was not confirmed: the record may already exist or be changed. Check the instance first."
      .. (detail and "\n" .. detail or "")
  end
  if not guard.confirm(inst, what, { always = true, on = true, detail = detail }) then
    util.warn("Not sent.")
    return cb(false)
  end
  args = vim.list_extend(vim.deepcopy(args), { "--instance", inst, "--json" })
  errors.run_reviewed(what, args, { cwd = cfg().root, stdin = opts.stdin }, function(ok, data, res)
    if ok then
      unconfirmed[key] = nil
      return cb(true, type(data) == "table" and data or {})
    end
    if errors.notify(what, data, res, { write = true }).state == "unconfirmed" then
      attempt.unconfirmed = true
      if not opts.attempt then unconfirmed[key] = attempt end
    end
    local id = type(data) == "table" and type(data.details) == "table" and data.details.batchId
    if path.valid_id(id) then util.warn("See what was written with :NowSync batch " .. id) end
    cb(false, data)
  end)
end

--- Plain value of a field; references come as { link, value }.
local function plain(v)
  if type(v) == "table" then v = v.value end
  return v == nil and "" or tostring(v)
end

--- Show any result as indented JSON.
function M.show(title, data)
  view.open("data", {
    render = function(add)
      add(title, nil, "Title")
      view.hint(add, "y copy")
      add(util.pretty(data))
    end,
    keys = { y = { function() vim.fn.setreg('"', util.pretty(data)) end, "copy everything" } },
  })
end

--- cb(inst, table, sys_id) from the arguments, or from the current synced file.
local function target(args, usage, cb)
  if args[1] then
    if not is_table(args[1]) or not path.valid_id(args[2]) then return util.warn("Usage: " .. usage) end
    return instance.require(function(inst) cb(inst, args[1], args[2]) end)
  end
  local info, sys_id = require("nowsync.sync").record(vim.api.nvim_buf_get_name(0))
  if info then cb(info.instance, info.table, sys_id, info) end
end

-- one record ---------------------------------------------------------------------------------------

local function sorted_keys(t)
  local k = vim.tbl_keys(t)
  table.sort(k)
  return k
end

--- Edit some fields in a JSON buffer; only what changed is sent, in one request.
function M.edit(inst, tbl, sys_id, values, saved)
  form.open({
    title = tbl .. " " .. sys_id,
    hint = ":w sends the changed fields to " .. inst .. ", :q! drops them",
    body = values,
    submit = function(data, done, attempt)
      local changed = {}
      for k, v in pairs(data) do
        if values[k] ~= v then changed[k] = v end
      end
      if not next(changed) then
        util.notify("Nothing changed.")
        return done(true)
      end
      write(inst, ("Update %s of %s %s"):format(table.concat(sorted_keys(changed), ", "), tbl, sys_id),
        { "record", "update-batch", tbl, sys_id }, { stdin = vim.json.encode(changed), attempt = attempt }, function(ok, res)
          if not ok then return done(false) end
          local persisted, odd = type(res.persisted) == "table" and res.persisted or {}, {}
          for _, k in ipairs(sorted_keys(changed)) do
            local sent = changed[k] == vim.NIL and "" or tostring(changed[k])
            if plain(persisted[k]) ~= sent then table.insert(odd, k) end
          end
          if #odd > 0 then
            util.warn(("Sent, but the instance returned other values for: %s. Check the record."):format(table.concat(odd, ", ")))
          else
            util.notify(("Updated %s on %s"):format(util.plural(vim.tbl_count(changed), "field"), inst))
          end
          for _, w in ipairs(type(res.warnings) == "table" and res.warnings or {}) do util.warn(tostring(w)) end
          done(true)
          if saved then saved() end
        end)
    end,
  })
end

function M.open(inst, tbl, sys_id)
  local call = { "record", "get", tbl, sys_id }
  read("Reading the record", inst, call, function(data)
    local rec = type(data.record) == "table" and data.record or {}
    local function reload()
      read("Reading the record again", inst, call, function(new)
        rec = type(new.record) == "table" and new.record or {}
        view.refresh("record")
      end)
    end
    view.open("record", {
      render = function(add)
        add(("%s %s on %s"):format(tbl, sys_id, inst), nil, "Title")
        view.hint(add, "e edit field  E edit all  o browser  a attachments  p pull  D delete")
        for _, k in ipairs(sorted_keys(rec)) do
          add(("%-32s %s"):format(k, (plain(rec[k]):gsub("%s*\n.*", " ..."):sub(1, 200))), { field = k })
        end
      end,
      keys = {
        e = { function(it)
          if it then M.edit(inst, tbl, sys_id, { [it.field] = plain(rec[it.field]) }, reload) end
        end, "edit the field under the cursor" },
        E = { function()
          local values = {}
          for k, v in pairs(rec) do
            if not k:match("^sys_") then values[k] = plain(v) end
          end
          M.edit(inst, tbl, sys_id, values, reload)
        end, "edit all fields" },
        o = { function() vim.ui.open(instance.record_url({ instance = inst, table = tbl }, sys_id)) end, "open in the browser" },
        a = { function() M.attachments(inst, tbl, sys_id) end, "list attachments" },
        p = { function() require("nowsync.scope").open_field(inst, tbl, sys_id) end, "pull / open the script files" },
        D = { function() M.delete(inst, tbl, sys_id) end, "delete the record" },
      },
    })
  end)
end

--- After a delete the files stay, but they must not point at the deleted record any more.
local function forget(info, sys_id)
  local map = util.read_json(info.map) or {}
  if map[info.name] ~= sys_id then return end
  map[info.name] = nil
  util.write_file(info.map, util.encode_map(map), true)
  local queue = require("nowsync.queue")
  for _, e in ipairs(queue.list()) do
    if e.info.map == info.map and e.info.name == info.name then queue.remove(e.file) end
  end
  util.notify("The local files are kept; :NowSync create would make the record again.")
end

--- Look first (--dry-run), then ask, then delete.
function M.delete(inst, tbl, sys_id, info)
  read("Checking the record", inst, { "record", "delete", tbl, sys_id, "--dry-run" }, function(found)
    local name = found.display or (type(found.record) == "table" and (found.record.name or found.record.number)) or sys_id
    write(inst, ("DELETE %s '%s'"):format(tbl, tostring(name)), { "record", "delete", tbl, sys_id, "--confirm" },
      { detail = "sys_id " .. sys_id .. ". This can't be undone from here." }, function(ok)
        if not ok then return end
        util.notify(("Deleted %s '%s' on %s"):format(tbl, tostring(name), inst))
        local file = not info and require("nowsync.scope").find_local(inst, tbl, sys_id)
        info = info or file and path.parse(file)
        if info and not info.sys_id then forget(info, sys_id) end
      end)
  end)
end

-- lists --------------------------------------------------------------------------------------------

--- :NowSync query <table> [encoded query] [fields=a,b] [limit=n]
function M.query(args)
  local tbl = table.remove(args, 1)
  if not is_table(tbl) then return util.warn("Usage: :NowSync query <table> [encoded query] [fields=a,b] [limit=n]") end
  local fields, limit, rest = nil, "50", {}
  for _, a in ipairs(args) do
    local f, n = a:match("^fields=([%w_%.,]+)$"), a:match("^limit=(%d+)$")
    if f then fields = f elseif n then limit = n else table.insert(rest, a) end
  end
  local query = table.concat(rest, " ")
  if vim.startswith(query, "-") then return util.warn("Not an encoded query: " .. query) end
  instance.require(function(inst)
    local call = { "query", tbl }
    if query ~= "" then table.insert(call, query) end
    if fields then
      if not ("," .. fields .. ","):find(",sys_id,", 1, true) then fields = "sys_id," .. fields end
      vim.list_extend(call, { "--fields", fields })
    end
    vim.list_extend(call, { "--limit", limit, "--no-links" })
    read("Query", inst, call, function(data)
      local rows = data.records or {}
      local function on(fn) return function(it) if it and path.valid_id(it.sys_id) then fn(it.sys_id) end end end
      view.open("query", {
        render = function(add)
          add(("%s on %s: %d%s"):format(tbl, inst, #rows, data.total and " of " .. tostring(data.total) or data.more and "+" or ""),
            nil, "Title")
          view.hint(add, "<CR> show  o browser  p pull  a attachments  D delete")
          if data.note then add(tostring(data.note), nil, "Comment") end
          for _, r in ipairs(rows) do
            local cells = {}
            for _, k in ipairs(fields and vim.split(fields, ",") or sorted_keys(r)) do
              if k ~= "sys_id" then table.insert(cells, (plain(r[k]):gsub("%s*\n.*", " ...")):sub(1, 80)) end
            end
            add(#cells > 0 and table.concat(cells, "  |  ") or tostring(r.sys_id), r)
          end
        end,
        keys = {
          ["<CR>"] = { on(function(id) M.open(inst, tbl, id) end), "show the record" },
          o = { on(function(id) vim.ui.open(instance.record_url({ instance = inst, table = tbl }, id)) end), "open in the browser" },
          p = { on(function(id) require("nowsync.scope").open_field(inst, tbl, id) end), "pull / open the script files" },
          a = { on(function(id) M.attachments(inst, tbl, id) end), "list attachments" },
          D = { on(function(id) M.delete(inst, tbl, id) end), "delete the record" },
        },
      })
    end)
  end)
end

-- creating -----------------------------------------------------------------------------------------

--- Default value as text; nil for none and for a script, which only the instance can evaluate.
function M.literal_default(v)
  if type(v) ~= "string" and type(v) ~= "number" then return nil end
  v = tostring(v)
  if v == "" or v:lower():match("^%s*javascript:") then return nil end
  return v
end

--- Names of the mandatory columns that nothing fills in by itself, and the default values the instance
--- reports. cb(list, defaults), empty when unreadable.
function M.mandatory(inst, tbl, cb)
  util.snu({ "schema", tbl, "--instance", inst, "--json" }, {}, function(ok, cols)
    cols = ok and type(cols) == "table" and (vim.islist(cols) and cols or cols.columns or cols.fields) or {}
    local out, defaults = {}, {}
    for _, c in ipairs(cols) do
      if type(c.name) == "string" then defaults[c.name] = M.literal_default(c.defaultValue) end
      if c.mandatory and not c.readOnly and type(c.name) == "string" and not c.name:match("^sys_") then
        table.insert(out, c.name)
      end
    end
    table.sort(out)
    cb(out, defaults)
  end)
end

local function create(inst, tbl, fields, scope, what, attempt, cb)
  local args = { "record", "create", tbl, "--fields", vim.json.encode(fields) }
  if scope then vim.list_extend(args, { "--scope", scope }) end
  write(inst, what, args, { attempt = attempt }, function(ok, data)
    if not ok then return cb(false) end
    local rec = type(data.record) == "table" and data.record or data
    cb(true, path.valid_id(plain(data.sys_id ~= nil and data.sys_id or rec.sys_id)), rec)
  end)
end

local function without_empty(t)
  local out = {}
  for k, v in pairs(t) do
    if v ~= "" and v ~= vim.NIL then out[k] = v end
  end
  return out
end

--- Scope of the current file, for rows of a scoped application.
local function here() return path.context(vim.api.nvim_buf_get_name(0)).scope end

function M.new(tbl)
  local scope = here()
  if scope == "global" then scope = nil end
  instance.require(function(inst)
    M.mandatory(inst, tbl, function(names, defaults)
      local body = vim.empty_dict()
      for _, n in ipairs(#names > 0 and names or { "short_description" }) do body[n] = defaults[n] or "" end
      form.open({ title = "new " .. tbl, body = body, submit = function(data, done, attempt)
        local fields = without_empty(data)
        if not next(fields) then
          util.warn("No values given.")
          return done(false)
        end
        create(inst, tbl, fields, scope, "Create a record in " .. tbl, attempt, function(ok, id)
          done(ok)
          if ok then util.notify(("Created %s %s on %s"):format(tbl, id or "", inst)) end
          if id then M.open(inst, tbl, id) end
        end)
      end })
    end)
  end)
end

--- :NowSync record [table sys_id] | new <table> | edit | delete
function M.command(args)
  local what = args[1]
  if what == "new" then
    if not is_table(args[2]) then return util.warn("Usage: :NowSync record new <table>") end
    return M.new(args[2])
  end
  if what == "delete" then
    return target(vim.list_slice(args, 2), ":NowSync record delete [<table> <sys_id>]", M.delete)
  end
  target(args, ":NowSync record [<table> <sys_id>] | new <table> | delete", M.open)
end

-- batches ------------------------------------------------------------------------------------------

--- data: the report of a batch, one entry per row in data.rows. snu sends it as the result only when every
--- row succeeded, otherwise as the details of an error.
local function batch_report(title, data)
  local count = {}
  for _, r in ipairs(type(data.rows) == "table" and data.rows or {}) do
    if type(r) == "table" and r.outcome then count[r.outcome] = (count[r.outcome] or 0) + 1 end
  end
  local bits = {}
  for _, k in ipairs(sorted_keys(count)) do table.insert(bits, count[k] .. " " .. k:gsub("_", " ")) end
  if data.running then table.insert(bits, "still running") end
  M.show(title .. (#bits > 0 and ": " .. table.concat(bits, ", ") or ""), data)
end

--- The report inside a failed answer, or nil.
local function failed_report(data)
  local d = type(data) == "table" and data.details
  return type(d) == "table" and type(d.rows) == "table" and #d.rows > 0 and d or nil
end

--- Rows that were surely not written. The other unfinished ones may exist, so they only go into the report.
local function unsent(rows, report)
  local by, rest = {}, {}
  for _, r in ipairs(report.rows) do
    if type(r) == "table" and type(r.index) == "number" then by[r.index + 1] = r end
  end
  for i, row in ipairs(rows) do
    local r = by[i]
    if r and r.outcome ~= "succeeded" then r.row = row end
    if r and (r.outcome == "failed" or r.outcome == "not_attempted") then table.insert(rest, row) end
  end
  return rest
end

--- Ask, then send rows. done(true), or done(false, rest) with the rows that can be sent again; rest is nil
--- when nothing is known about any row.
local function send_rows(inst, what, title, call, rows, attempt, done)
  local before = attempt.unconfirmed
  write(inst, what, call, { stdin = vim.json.encode(rows), attempt = attempt,
    detail = "Rows that succeed are not undone when a later one fails." }, function(ok, data)
    if ok then
      done(true)
      return batch_report(title, data)
    end
    local report = failed_report(data)
    if not report then return done(false) end
    attempt.unconfirmed = before -- the outcome of each row that stays is known
    local rest = unsent(rows, report)
    done(#rest == 0, rest)
    batch_report(title, report)
    if #rest > 0 then util.notify(util.plural(#rest, "row") .. " not written; the buffer now holds only those.") end
  end)
end

local function edit_rows(inst, mode, tbl, scope, body)
  local title = mode .. " rows in " .. tbl
  form.open({
    title = title,
    hint = "a JSON array of up to 200 rows; :w checks and sends them",
    body = body,
    submit = function(rows, done, attempt)
      if not vim.islist(rows) or #rows == 0 or #rows > 200 then
        util.error("Give a JSON array of 1 to 200 rows.")
        return done(false)
      end
      local call = { "record", mode .. "-many", tbl }
      if mode == "create" and scope and scope ~= "global" then vim.list_extend(call, { "--scope", scope }) end
      local dry = vim.list_extend(vim.deepcopy(call), { "--dry-run", "--instance", inst, "--json" })
      util.snu(dry, { stdin = vim.json.encode(rows) }, function(ok, data, res)
        if not ok then
          errors.notify("Checking the rows", data, res)
          return done(false)
        end
        send_rows(inst, ("%s %s in %s"):format(mode == "create" and "Create" or "Update", util.plural(#rows, "record"), tbl),
          title, call, rows, attempt, done)
      end)
    end,
  })
end

--- :NowSync batch create|update <table>  or  :NowSync batch <batchId>
function M.batch(args)
  local mode, tbl = args[1], args[2]
  if mode ~= "create" and mode ~= "update" then
    if not path.valid_id(mode) then return util.warn("Usage: :NowSync batch create|update <table>, or :NowSync batch <batchId>") end
    return instance.require(function(inst)
      util.snu({ "batch", "result", mode, "--instance", inst, "--json" }, { cwd = cfg().root }, function(ok, data, res)
        local report = ok and type(data) == "table" and data or failed_report(data)
        if not report then return errors.notify("Batch result", data, res) end
        batch_report("Batch " .. mode, report)
      end)
    end)
  end
  if not is_table(tbl) then return util.warn("Usage: :NowSync batch " .. mode .. " <table>") end
  local scope = here()
  instance.require(function(inst)
    edit_rows(inst, mode, tbl, scope, { mode == "create" and { short_description = "" } or { sys_id = "", short_description = "" } })
  end)
end

-- attachments --------------------------------------------------------------------------------------

function M.attachments(inst, tbl, sys_id)
  read("Listing attachments", inst, { "query", "sys_attachment",
    ("table_name=%s^table_sys_id=%s^ORDERBYfile_name"):format(tbl, sys_id), "--fields",
    "sys_id,file_name,size_bytes,content_type,sys_created_on", "--limit", "200", "--no-links" }, function(data)
    local function again() M.attachments(inst, tbl, sys_id) end
    view.open("attachments", {
      render = function(add)
        add(("Attachments of %s %s on %s"):format(tbl, sys_id, inst), nil, "Title")
        view.hint(add, "<CR> download  u upload  D delete")
        if #(data.records or {}) == 0 then add("None.") end
        for _, a in ipairs(data.records or {}) do
          add(("%-48s %10s  %s"):format(plain(a.file_name), plain(a.size_bytes), plain(a.content_type)), a)
        end
      end,
      keys = {
        ["<CR>"] = { function(a) if a and path.valid_id(a.sys_id) then M.download(inst, a.sys_id) end end, "download and open" },
        u = { function()
          vim.ui.input({ prompt = "File to attach: ", completion = "file", default = cfg().root .. "/" }, function(f)
            if f and f ~= "" then M.upload(inst, tbl, sys_id, f, again) end
          end)
        end, "attach a file" },
        D = { function(a)
          if not a or not path.valid_id(a.sys_id) then return end
          write(inst, ("DELETE attachment '%s'"):format(plain(a.file_name)), { "attachment", "delete", a.sys_id, "--confirm" }, {},
            function(ok) if ok then again() end end)
        end, "delete the attachment" },
      },
    })
  end)
end

function M.download(inst, id, overwrite)
  local args = { "attachment", "download", id, "--instance", inst, "--json" }
  if overwrite then table.insert(args, "--overwrite") end
  util.snu(args, { cwd = cfg().root }, function(ok, data, res)
    if not ok then
      if data and data.code == "E_FILE_EXISTS" and not overwrite then
        if vim.fn.confirm("This attachment was downloaded before. Replace the local file?", "&No\n&Yes", 1) == 2 then
          M.download(inst, id, true)
        end
        return
      end
      return errors.notify("Download", data, res)
    end
    local file = type(data) == "table" and data.filePath
    if type(file) ~= "string" then return util.warn("snu returned no file.") end
    util.notify("Downloaded " .. file)
    -- opened only on request: an attachment can be anything
    vim.fn.setreg('"', file)
  end)
end

--- The bridge only reads files below its own folder.
function M.upload(inst, tbl, sys_id, file, cb)
  file = vim.uv.fs_realpath(vim.fn.fnamemodify(vim.fn.expand(file), ":p"))
  local root = vim.uv.fs_realpath(cfg().root)
  if not file or vim.fn.filereadable(file) == 0 then return util.warn("No such file.") end
  if not vim.startswith(vim.fs.normalize(file), vim.fs.normalize(root) .. "/") then
    return util.warn(("snu can only attach files below %s. Copy it there first."):format(cfg().root))
  end
  write(inst, ("Attach '%s' to %s %s"):format(vim.fs.basename(file), tbl, sys_id),
    { "attachment", "upload", tbl, sys_id, "--file", file }, {}, function(ok)
      if not ok then return end
      util.notify("Attached " .. vim.fs.basename(file))
      if cb then cb() end
    end)
end

--- :NowSync attachments [table sys_id]   /   :NowSync attach <file>
function M.attachments_command(args) target(args, ":NowSync attachments [<table> <sys_id>]", M.attachments) end

function M.attach(file)
  if not file or file == "" then return util.warn("Usage: :NowSync attach <file> (in a synced file)") end
  target({}, "", function(inst, tbl, id) M.upload(inst, tbl, id, file) end)
end

-- applications -------------------------------------------------------------------------------------

local function slug(s) return (s:lower():gsub("[^%w]+", "_"):gsub("^_+", ""):gsub("_+$", "")) end

--- :NowSync app new [name]
function M.new_app(name)
  instance.require(function(inst)
    form.open({
      title = "new application",
      hint = "the scope can't be changed later; :w creates it",
      body = { name = name or "", scope = "x_vendor_" .. slug(name or "app"), short_description = "", version = "1.0.0" },
      submit = function(data, done, attempt)
        local scope = tostring(data.scope or "")
        if not scope:match("^x_[a-z0-9]+_[a-z0-9_]+$") or #scope > 18 or scope:match("^x_vendor_") then
          util.warn("The scope must look like x_<your vendor prefix>_<app>, at most 18 characters.")
          return done(false)
        end
        if (data.name or "") == "" then
          util.warn("The application needs a name.")
          return done(false)
        end
        create(inst, "sys_app", without_empty(data), nil, ("Create application '%s' (%s)"):format(data.name, scope), attempt, function(ok, id)
          done(ok)
          if ok then util.notify(("Created %s (%s). :NowSync switch application selects it."):format(data.name, id or scope)) end
        end)
      end,
    })
  end)
end

--- sys_id of a table's own definition. cb(id|nil), or failed() when it can't be read
local function table_id(inst, name, cb, failed)
  read("Looking up " .. name, inst, { "query", "sys_db_object", "name=" .. name, "--fields", "sys_id,name", "--limit", "1", "--no-links" },
    function(data) cb(data.records and data.records[1] and path.valid_id(data.records[1].sys_id)) end, failed)
end

--- :NowSync table new <name>. The scope is the one of the current file.
function M.new_table(name)
  local scope = here() or "global"
  instance.require(function(inst)
    local full = name or ""
    if scope ~= "global" and not vim.startswith(full, scope .. "_") then full = scope .. "_" .. full end
    form.open({
      title = "new table",
      hint = "extends: parent table name or empty; :w creates it in " .. scope,
      body = { name = full, label = name and (name:gsub("_", " "):gsub("^%l", string.upper)) or "", extends = "" },
      submit = function(data, done, attempt)
        local parent = data.extends
        if not is_table(data.name) or parent and parent ~= "" and not is_table(parent) then
          util.warn("Table names hold letters, digits and _ only.")
          return done(false)
        end
        local function make(parent_id)
          local fields = { name = data.name, label = data.label, super_class = parent_id }
          create(inst, "sys_db_object", fields, scope ~= "global" and scope or nil,
            ("Create table %s%s in scope %s"):format(data.name, parent_id and " extending " .. parent or "", scope), attempt, function(ok)
              done(ok)
              if ok then util.notify(("Created %s. Add columns with :NowSync table column %s"):format(data.name, data.name)) end
            end)
        end
        if not parent or parent == "" then return make() end
        table_id(inst, parent, function(id)
          if id then return make(id) end
          util.warn("No table named " .. parent .. " on " .. inst .. ".")
          done(false)
        end, function() done(false) end)
      end,
    })
  end)
end

--- :NowSync table column <table> [element] [type]
function M.new_column(tbl, element, kind)
  if not is_table(tbl) then return util.warn("Usage: :NowSync table column <table> [name] [type]") end
  local scope = here()
  if scope == "global" then scope = nil end
  instance.require(function(inst)
    form.open({
      title = "new column of " .. tbl,
      hint = "choices: list of values, or empty; :w creates it",
      body = { element = element or "", column_label = element and (element:gsub("_", " "):gsub("^%l", string.upper)) or "",
        internal_type = kind or "string", max_length = "40", reference = "", default_value = "", mandatory = false,
        read_only = false, display = false, choices = {} },
      submit = function(data, done, attempt)
        if not is_table(data.element) then
          util.warn("The column needs a name of letters, digits and _.")
          return done(false)
        end
        local rows = {}
        for i, c in ipairs(type(data.choices) == "table" and data.choices or {}) do
          local value, label = c, c
          if type(c) == "table" then value, label = c.value, c.label or c.value end
          table.insert(rows, { name = tbl, element = data.element, value = tostring(value), label = tostring(label), sequence = i * 10 })
        end
        local fields = without_empty(data)
        fields.choices, fields.name = nil, tbl
        if #rows > 0 then fields.choice = fields.choice or 1 end
        if fields.internal_type ~= "string" and fields.internal_type ~= "choice" then fields.max_length = nil end
        create(inst, "sys_dictionary", fields, scope, ("Create column %s (%s) on %s"):format(data.element, data.internal_type, tbl),
          attempt, function(ok)
            done(ok)
            if not ok then return end
            util.notify(("Created %s.%s on %s"):format(tbl, data.element, inst))
            if #rows == 0 then return end
            local call = { "record", "create-many", "sys_choice" }
            if scope then vim.list_extend(call, { "--scope", scope }) end
            send_rows(inst, ("Create %s for %s.%s"):format(util.plural(#rows, "choice"), tbl, data.element),
              "Choices of " .. data.element, call, rows, {}, function(_, rest)
                if rest and #rest > 0 then edit_rows(inst, "create", "sys_choice", scope, rest) end
              end)
          end)
      end,
    })
  end)
end

function M.table_command(args)
  if args[1] == "new" then return M.new_table(args[2]) end
  if args[1] == "column" then return M.new_column(args[2], args[3], args[4]) end
  util.warn("Usage: :NowSync table new <name> | column <table> [name] [type]")
end

function M.app_command(args)
  if args[1] == "new" then return M.new_app(#args > 1 and table.concat(args, " ", 2) or nil) end
  util.warn("Usage: :NowSync app new [name]")
end

-- the rest -----------------------------------------------------------------------------------------

--- :NowSync analyze table|catalog_item [scope]
function M.analyze(kind, scope)
  if kind ~= "table" and kind ~= "catalog_item" then return util.warn("Usage: :NowSync analyze table|catalog_item [scope]") end
  if scope and not scope:match("^%w[%w_]*$") then return util.warn("Not a scope: " .. scope) end
  instance.require(function(inst)
    util.notify("Reading existing records on " .. inst .. "; this can take minutes.")
    local args = { "type", "analyze", kind }
    if scope then vim.list_extend(args, { "--scope", scope }) end
    read("Analysis", inst, args, function(data) M.show(("How %s records are built on %s"):format(kind, inst), data) end)
  end)
end

local METHODS = { GET = true, POST = true, PUT = true, PATCH = true, DELETE = true }

--- :NowSync rest [METHOD] <endpoint>
function M.rest(args)
  local method = METHODS[(args[1] or ""):upper()] and table.remove(args, 1):upper() or "GET"
  local endpoint = args[1]
  if not endpoint or not vim.startswith(endpoint, "/") then return util.warn("Usage: :NowSync rest [GET|POST|PUT|PATCH|DELETE] /api/...") end
  instance.require(function(inst)
    if method == "GET" then
      return read("Request", inst, { "rest", endpoint }, function(data) M.show("GET " .. endpoint, data) end)
    end
    local function send(body, done)
      local call = { "rest", endpoint, "--method", method }
      if body then vim.list_extend(call, { "--body", vim.json.encode(body) }) end
      write(inst, method .. " " .. endpoint, call, {}, function(ok, data)
        done(ok)
        if ok then M.show(method .. " " .. endpoint, data) end
      end)
    end
    if method == "DELETE" then return send(nil, function() end) end
    form.open({ title = method .. " " .. endpoint, body = vim.empty_dict(), submit = send })
  end)
end

return M
