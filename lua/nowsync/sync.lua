local util = require("nowsync.util")
local path = require("nowsync.path")
local errors = require("nowsync.errors")
local known = require("nowsync.known")

local M = {}

local function cfg() return require("nowsync.config").options end
local function queue() return require("nowsync.queue") end

--- Push one file now. Always goes through the production guard (opts is accepted for compatibility).
function M.push(file)
  return queue().sync({ file })
end

--- Write the buffer if needed, then push it.
function M.save()
  local file = vim.api.nvim_buf_get_name(0)
  if vim.bo.modified then
    require("nowsync.save").skip(file)
    vim.cmd.write()
  end
  M.push(file)
end

--- Current file as a record, or nil after telling the user why not.
function M.record(file)
  local info, why = path.parse(file)
  local sys_id = info and path.sys_id(info)
  if not sys_id then
    util.warn(why or "Not a synced file (or no sys_id in _map.json).")
    return nil
  end
  return info, sys_id
end

--- Files a pull reported, as absolute paths. Marks them as known content.
function M.pulled_files(records)
  local files, skipped = {}, {}
  for _, r in ipairs(records or {}) do
    for _, f in ipairs(r.files or {}) do
      local file = util.in_root(f.path)
      if file and f.action == "skipped_empty" then
        table.insert(skipped, file)
      elseif file then
        known.synced(file)
        table.insert(files, file)
      end
    end
  end
  return files, skipped
end

--- Files under `prefix` that a pull could overwrite: unsaved buffers and queued files.
function M.at_risk(prefix)
  if util.is_windows() then
    local slash = prefix:sub(-1) == "/"
    prefix = util.normalize(prefix) .. (slash and "/" or "")
  end
  local out = {}
  for _, e in ipairs(queue().list()) do
    if vim.startswith(e.file, prefix) then out[e.file] = true end
  end
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    local name = util.normalize(vim.api.nvim_buf_get_name(b))
    if vim.bo[b].modified and vim.startswith(name, prefix) then out[name] = true end
  end
  local files = vim.tbl_keys(out)
  table.sort(files)
  return files
end

--- Ask before a pull that may overwrite local work. files = the ones at risk, when the caller knows them.
function M.confirm_overwrite(prefix, files)
  files = files or M.at_risk(prefix)
  if #files == 0 then return true end
  local names = vim.tbl_map(function(f) return f:sub(#cfg().root + 2) end, vim.list_slice(files, 1, 10))
  return vim.fn.confirm("These files have changes that are not on the instance; the pull may overwrite them:\n"
    .. table.concat(names, "\n") .. "\nContinue?", "&No\n&Yes", 1) == 2
end

local asked = {} -- sys_id .. new name -> true: a rename is offered once per session

--- snu keeps the local name of a record that was renamed on the instance. Offer to follow the new name.
function M.offer_renames(records)
  local list, lines = {}, {}
  for _, r in ipairs(records or {}) do
    local file = r.files and r.files[1] and util.in_root(r.files[1].path)
    local info = file and path.parse(file)
    local id = path.valid_id(r.sys_id)
    if info and id and not info.sys_id and type(r.name) == "string" and r.name ~= id then
      local want = util.file_name(vim.trim(r.name))
      -- snu adds this suffix when two records have the same name
      local twin = want .. "-" .. (id:sub(1, 2) .. id:sub(-2)):upper()
      local key = id .. want
      if want ~= "" and info.name ~= want and info.name ~= twin and not asked[key] then
        asked[key] = true
        table.insert(list, { file = file, name = want })
        table.insert(lines, ("%s/%s -> %s"):format(info.table, info.name, want))
      end
    end
  end
  if #list == 0 then return end
  vim.schedule(function()
    local shown = table.concat(vim.list_slice(lines, 1, 10), "\n") .. (#lines > 10 and "\n..." or "")
    if vim.fn.confirm("Renamed on the instance. Rename the local files too?\n" .. shown, "&No\n&Yes", 1) ~= 2 then return end
    for _, r in ipairs(list) do M.rename(r.file, r.name) end
  end)
end

--- Run a snu command that writes workspace files, with the file monitor held until it is finished.
function M.run_pull(args, cb)
  local monitor = require("nowsync.monitor")
  monitor.hold()
  util.snu(args, { cwd = cfg().root }, function(ok, data, res)
    local pass, err = pcall(cb, ok, data, res)
    monitor.release()
    if not pass then error(err, 0) end
  end)
end

--- Pull records and open the files. opts: { sys_id, fields, on_done = function(files, skipped, data) }
function M.pull(tbl, query, opts)
  opts = opts or {}
  if not tbl:match("^[%w_]+$") then return util.warn("Not a table name: " .. tbl) end
  if query and vim.startswith(query, "-") then return util.warn("Not an encoded query: " .. query) end
  require("nowsync.instance").resolve(function(inst)
    if inst and not opts.on_done then
      for _, scope in ipairs(vim.fn.glob(cfg().root .. "/" .. inst .. "/*", true, true)) do
        if not M.confirm_overwrite(scope .. "/" .. tbl .. "/") then return end
      end
    end
    local args = { "pull", tbl }
    if query and query ~= "" then table.insert(args, query) end
    if opts.sys_id then vim.list_extend(args, { "--sys-id", opts.sys_id }) end
    if opts.fields then vim.list_extend(args, { "--fields", opts.fields }) end
    if inst then vim.list_extend(args, { "--instance", inst }) end
    table.insert(args, "--json")
    M.run_pull(args, function(ok, data, res)
      if not ok then return errors.notify("Pull", data, res) end
      local recs = type(data) == "table" and (data.records or (data.result and data.result.records)) or {}
      local files, skipped = M.pulled_files(recs)
      for _, f in ipairs(files) do
        if not util.is_modified(f) then queue().remove(f) end
      end
      M.offer_renames(recs)
      if opts.on_done then return opts.on_done(files, skipped, data) end
      for i, f in ipairs(files) do
        if i <= 20 then util.edit(f) end
      end
      vim.cmd("checktime")
      util.notify(("Pulled %d file(s) from %d record(s)%s"):format(#files, #recs,
        #files > 20 and "; opened the first 20" or ""))
      if type(data) == "table" and data.warnings and #data.warnings > 0 then
        util.warn(table.concat(vim.tbl_map(tostring, data.warnings), "\n"))
      end
    end)
  end)
end

--- Fetch one field of a record. cb(value|nil)
function M.fetch_field(info, sys_id, field, cb, failed)
  util.snu({ "record", "get", info.table, sys_id, "--fields", field, "--instance", info.instance, "--json" },
    { cwd = cfg().root }, function(ok, data, res)
      if not ok and failed then return failed(data, res) end
      if not ok then return errors.notify("Reading " .. path.label(info), data, res) end
      local value = type(data) == "table" and type(data.record) == "table" and data.record[field]
      if type(value) == "table" then value = value.value end
      cb(type(value) == "string" and value or nil)
    end)
end

local function store(file, value)
  local ok, err = util.write_file(file, value)
  if not ok then
    util.error(("Refresh failed: %s could not be written: %s"):format(file, err or "unknown error"))
    return false
  end
  known.synced(file, util.hash(value), value)
  queue().remove(file)
  util.reload(file, true)
  return true
end

--- Replace the current file with the instance's value of that one field. Other files stay as they are.
function M.refresh(file)
  local info, sys_id = M.record(file)
  if not info then return end
  if path.is_variable(info) then return util.warn("Flow variable fields can't be read back; send it from the browser again.") end
  M.fetch_field(info, sys_id, info.field, function(value)
    if not value then
      return util.error(("Refresh stopped: %s could not be read on %s; the file was not changed."):format(
        path.label(info), info.instance))
    end
    local disk = util.read_file(file)
    if disk == value and not util.is_modified(file) then
      known.synced(file)
      queue().remove(file)
      return util.notify(path.label(info) .. " is already up to date")
    end
    -- Only a file that is still what this session last saw on the instance is replaced without asking.
    local edited = util.is_modified(file) or queue().get(file) ~= nil
    if edited or (disk and not known.is_synced(file, disk)) then
      local ans = vim.fn.confirm(path.label(info) .. (edited and " has local changes that are not on "
        or " may have local changes: it differs from the version on ") .. info.instance .. ".",
        "&Keep mine\n&Overwrite with the instance version\n&Show diff", 1)
      if ans == 3 then
        return require("nowsync.diff").open(file, value, info.instance .. " (now)")
      elseif ans ~= 2 then
        return
      end
    end
    if store(file, value) then util.notify("Refreshed " .. path.label(info) .. " from " .. info.instance) end
  end)
end

--- Pull every code field of the current record again.
function M.refresh_record(file)
  local info, sys_id = M.record(file)
  if not info then return end
  local dir = vim.fs.dirname(info.map) .. "/" .. info.name
  local prefix = path.FOLDER_TABLES[info.table] and dir .. "/" or dir .. "."
  if not M.confirm_overwrite(prefix) then return end
  local ticks = {} -- the answer above covers the edits made so far, not those typed while the pull runs
  for _, b in ipairs(vim.api.nvim_list_bufs()) do ticks[b] = vim.api.nvim_buf_get_changedtick(b) end
  M.pull(info.table, nil, { sys_id = sys_id, on_done = function(files)
    local kept = {}
    for _, f in ipairs(files) do
      local b = util.buf_for(f)
      if b and vim.bo[b].modified and vim.api.nvim_buf_get_changedtick(b) ~= ticks[b] then
        table.insert(kept, vim.fs.basename(f))
      else
        util.reload(f, true)
      end
    end
    util.notify(("Refreshed %s of %s/%s"):format(util.plural(#files, "file"), info.table, info.name))
    if #kept > 0 then
      util.warn("Kept your unsaved edits made during the refresh: " .. table.concat(kept, ", ")
        .. ". The files on disk have the instance version; compare with :NowSync diff before saving.")
    end
  end })
end

--- Compare the current file with the instance.
function M.diff(file)
  local info, sys_id = M.record(file)
  if not info then return end
  M.fetch_field(info, sys_id, info.field, function(value)
    if not value then return util.error(path.label(info) .. " could not be read on " .. info.instance) end
    require("nowsync.diff").open(file, value, info.instance .. " (now)")
  end)
end

--- Open the current record in the browser.
function M.open_in_browser(file)
  local info, sys_id = M.record(file)
  if info then vim.ui.open(require("nowsync.instance").record_url(info, sys_id)) end
end

--- Rename a record's local files and its _map.json key together. The instance is not touched.
function M.rename(file, new)
  local info = path.parse(file)
  if not info or not new or new == "" then return util.warn("Usage: :NowSync rename <new name> (in a synced file)") end
  if info.table == "sp_ng_template" and info.sys_id then return util.warn("Widget templates can't be renamed.") end
  new = util.file_name(new)
  local dir = vim.fs.dirname(info.map)
  local map = util.read_json(info.map) or {}
  if not util.is_segment(new) or new:match("^[._]") then return util.warn("Not a usable file name.") end
  if map[new] then return util.warn("'" .. new .. "' is already used in this folder.") end
  local folder = path.FOLDER_TABLES[info.table]
  if #M.at_risk(dir .. "/" .. info.name .. (folder and "/" or ".")) > 0 then
    return util.warn("Push or drop the unsaved and queued changes of this record first.")
  end
  local moves = {}
  if folder then
    moves[dir .. "/" .. info.name] = dir .. "/" .. new
  else
    for f in vim.fs.dir(dir) do
      if vim.startswith(f, info.name .. ".") then moves[dir .. "/" .. f] = dir .. "/" .. new .. f:sub(#info.name + 1) end
    end
  end
  for _, to in pairs(moves) do
    if vim.uv.fs_stat(to) then return util.warn(to .. " already exists.") end
  end
  local monitor = require("nowsync.monitor")
  monitor.hold()
  local moved = {}
  local function failed(err)
    for old, target in pairs(moved) do
      local ok, reason = vim.uv.fs_rename(target, old)
      if not ok then err = err .. "\nCould not restore " .. old .. ": " .. tostring(reason) end
    end
    monitor.release()
    util.error("Rename failed: " .. err)
  end
  for from, to in pairs(moves) do
    local ok, err = vim.uv.fs_rename(from, to)
    if not ok then return failed(tostring(err)) end
    moved[from] = to
  end
  if map[info.name] then
    map[new], map[info.name] = map[info.name], nil
    local ok, err = util.write_file(info.map, util.encode_map(map), true)
    if not ok then return failed(tostring(err)) end
  end
  for from, to in pairs(moves) do
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      local name = util.normalize(vim.api.nvim_buf_get_name(b))
      if name == from or vim.startswith(name, from .. "/") then
        local target = to .. name:sub(#from + 1)
        vim.api.nvim_buf_set_name(b, target)
        vim.api.nvim_buf_call(b, function() vim.cmd("silent! edit!") end)
        known.mark(target)
      end
    end
  end
  monitor.release()
  util.notify(("Renamed %s to %s locally"):format(info.name, new))
end

return M
