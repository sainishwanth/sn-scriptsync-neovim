-- NOW SDK (Fluent) apps: deploy, pull, preview and a project panel, on top of `snu sdk`.
-- snu does the building, checking and installing; its private .snu/ files are only read here.
local util = require("nowsync.util")
local path = require("nowsync.path")
local errors = require("nowsync.errors")
local guard = require("nowsync.guard")
local view = require("nowsync.view")
local instance = require("nowsync.instance")

local M = {}

local running = {} -- util.path_key(project) -> what is running

local function choice_file() return vim.fs.joinpath(vim.fn.stdpath("state"), "nowsync", "sdk.json") end

-- finding the project ------------------------------------------------------------------------------

local SKIP = { node_modules = true, dist = true, target = true }

local function below(dir, depth, out)
  if vim.uv.fs_stat(dir .. "/now.config.json") then
    table.insert(out, dir)
    return
  end
  if depth == 0 then return end
  for name, kind in vim.fs.dir(dir) do
    if kind == "directory" and not SKIP[name] and name:sub(1, 1) ~= "." then below(dir .. "/" .. name, depth - 1, out) end
  end
end

--- cb(project): the one above the current file or working directory, else one below the workspace.
function M.project(cb)
  local start = vim.api.nvim_buf_get_name(0)
  if start == "" or start:match("^%a+://") then start = vim.fn.getcwd() .. "/x" end
  local hit = vim.fs.find("now.config.json", { upward = true, path = vim.fs.dirname(start) })[1]
    or vim.fs.find("now.config.json", { upward = true, path = vim.fn.getcwd() })[1]
  if hit then return cb(vim.fs.normalize(vim.fs.dirname(hit))) end
  local all = {}
  local root = require("nowsync.config").options.root
  if vim.uv.fs_stat(root) then below(root, 3, all) end
  if #all == 0 then return util.warn("No NOW SDK project (now.config.json) here or in the workspace.") end
  if #all == 1 then return cb(all[1]) end
  table.sort(all)
  vim.ui.select(all, { prompt = "NOW SDK project" }, function(p) if p then cb(p) end end)
end

--- Local facts about a project. problem = why deploy and pull can't work.
function M.describe(project)
  local conf = util.read_json(project .. "/now.config.json") or {}
  local pkg = util.read_json(project .. "/package.json")
  local sdk = util.read_json(project .. "/node_modules/@servicenow/sdk/package.json")
  local out = {
    dir = project,
    name = conf.name or vim.fs.basename(project),
    scope = conf.scope or "?",
    version = pkg and pkg.version,
    sdk = sdk and sdk.version,
    link = (util.read_json(project .. "/.snu/deploy.json") or {}).instance,
    deployed = util.read_json(project .. "/.snu/deployed.json"),
    pulled = util.read_json(project .. "/.snu/pull.json"),
  }
  if not pkg or not pkg.version then
    out.problem = "package.json with a version is missing"
  elseif not sdk then
    out.problem = "the NOW SDK is not installed in the project: run npm install"
  else
    local major, minor = tostring(sdk.version):match("^(%d+)%.(%d+)")
    if tonumber(major) ~= 4 or tonumber(minor) < 1 then
      out.problem = ("NOW SDK %s is not supported by snu (needs 4.1 or a later 4.x)"):format(sdk.version)
    end
  end
  return out
end

--- The bridge only accepts projects below its own folder, with symlinks resolved.
local function check_bridge(project, cb)
  local bridge = require("nowsync.bridge")
  bridge.status(function(up, st)
    if not up then return util.warn("The snu bridge is not running. :NowSync start") end
    local cwd = bridge.bridge_cwd(st.pid)
    local real = vim.uv.fs_realpath(project)
    if cwd and real and not util.is_within(real, cwd) then
      return util.error(("%s is outside the bridge folder %s, so snu would refuse it. Move or clone the project there; a "
        .. "symlink does not work."):format(real, cwd))
    end
    cb(real or project)
  end)
end

-- target instance ----------------------------------------------------------------------------------

local function choices() return util.read_json(choice_file()) or {} end

local function set_choice(project, name)
  local c = choices()
  c[util.path_key(project)] = name
  util.write_file(choice_file(), util.encode_map(c), true)
end

local function target(p) return choices()[util.path_key(p.dir)] or p.link end

--- :NowSync sdk instance [name]
function M.choose(project, name, cb)
  local function set(n)
    if not n or n == "" then return end
    if not util.is_segment(n) or vim.startswith(n, "-") then return util.warn("Not an instance name: " .. n) end
    set_choice(project, n)
    util.notify("Target instance of " .. vim.fs.basename(project) .. ": " .. n)
    if cb then cb(n) end
  end
  if name then return set(name) end
  local list = instance.list()
  local link = M.describe(project).link
  if link and not vim.tbl_contains(list, link) then table.insert(list, 1, link) end
  table.insert(list, "Other ...")
  vim.ui.select(list, { prompt = "Deploy to / pull from" }, function(n)
    if n == "Other ..." then return vim.ui.input({ prompt = "Instance name: " }, set) end
    set(n)
  end)
end

local function with_target(p, cb)
  local t = target(p)
  if t then return cb(t) end
  M.choose(p.dir, nil, cb)
end

-- running ------------------------------------------------------------------------------------------

--- The SDK reads from disk: offer to save. Returns false when the user stops.
local function saved(project)
  local dirty = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[b].modified and vim.bo[b].buftype == ""
      and util.is_within(vim.api.nvim_buf_get_name(b), project) then
      table.insert(dirty, b)
    end
  end
  if #dirty == 0 then return true end
  local ans = vim.fn.confirm(util.plural(#dirty, "file") .. " of this project have unsaved changes.",
    "&Cancel\n&Save them\n&Continue without", 1)
  if ans == 2 then
    for _, b in ipairs(dirty) do vim.api.nvim_buf_call(b, function() vim.cmd("silent write") end) end
  end
  return ans == 2 or ans == 3
end

--- Everything deploy, pull and preview have in common.
local function prepare(what, project_dir, cb)
  local function find(fn) if project_dir then fn(project_dir) else M.project(fn) end end
  find(function(project)
    local p = M.describe(project)
    if p.problem then return util.error("NOW SDK app " .. p.name .. ": " .. p.problem) end
    local key = util.path_key(project)
    if running[key] then return util.warn(("%s of %s is still running."):format(running[key], p.name)) end
    check_bridge(project, function(real)
      with_target(p, function(inst)
        if running[key] then return end
        if not saved(project) then return end
        cb(p, real, inst)
      end)
    end)
  end)
end

local function run(what, p, args, cb)
  local key = util.path_key(p.dir)
  if running[key] then return util.warn(("%s of %s is still running."):format(running[key], p.name)) end
  running[key] = what
  util.snu(args, {}, function(ok, data, res)
    running[key] = nil
    cb(ok, type(data) == "table" and data or {}, res)
  end)
end

local function change_line(c)
  local bits = { ("  %-8s %s"):format(c.status or "changed", c.label or c.path or c.file or "?") }
  if c.fields and #c.fields > 0 then table.insert(bits, "(" .. table.concat(c.fields, ", ") .. ")") end
  if c.reason then table.insert(bits, "- " .. c.reason) end
  return table.concat(bits, " ")
end

local function show_list(title, groups)
  view.open("sdk-result", { render = function(add)
    add(title, nil, "Title")
    view.hint(add, "")
    for _, g in ipairs(groups) do
      if g[2] and #g[2] > 0 then
        add(("%s (%d)"):format(g[1], #g[2]), nil, "Directory")
        for _, c in ipairs(g[2]) do add(type(c) == "table" and change_line(c) or "  " .. tostring(c)) end
      end
    end
  end })
end

local function sdk_error(what, p, data, res)
  local e = errors.describe(data, res, { write = what == "Deploy" })
  if e.code == "E_USER_REJECTED" then return util.notify(what .. " of " .. p.name .. " cancelled in the helper tab.") end
  if e.state == "unconfirmed" then
    return util.warn(("%s of %s: no clear answer (%s). Check the app on the instance; nowsync will not try again by itself.")
      :format(what, p.name, e.text))
  end
  local extra = e.details.reason and ("\n" .. tostring(e.details.reason)) or ""
  if e.details.trackerUrl then extra = extra .. "\n" .. tostring(e.details.trackerUrl) end
  util.error(("%s of %s failed%s: %s%s"):format(what, p.name, e.code and " (" .. e.code .. ")" or "", e.text, extra))
end

-- deploy -------------------------------------------------------------------------------------------

local deploy

local function deployed(p, inst, data, approved)
  set_choice(p.dir, nil) -- snu has updated its own link
  local lines = { ("Deployed %s %s to %s"):format(p.name, data.app and data.app.version or "", inst) }
  local warn = false
  if data.partial then
    warn = true
    local f = type(data.flowActivation) == "table" and data.flowActivation or {}
    table.insert(lines, ("The app is installed, but not every flow is active: %s of %s failed. %s"):format(
      tostring(f.failed or "?"), tostring(f.total or "?"), tostring(f.error or "")))
  end
  if data.instanceChecked == false then
    table.insert(lines, "First deploy from here: changes made on the instance were not checked.")
  end
  if data.statusMessage then table.insert(lines, tostring(data.statusMessage)) end
  if data.rollbackUrl then table.insert(lines, "Rollback: " .. data.rollbackUrl) end
  if approved and data.overwritten then
    local extra = {}
    for _, c in ipairs(data.overwritten) do
      local label = type(c) == "table" and (c.label or c.file) or tostring(c)
      if not approved[label] then table.insert(extra, label) end
    end
    if #extra > 0 then
      warn = true
      table.insert(lines, "Also overwritten, changed after you were asked: " .. table.concat(extra, ", "))
    end
  end
  util.notify(table.concat(lines, "\n"), warn and vim.log.levels.WARN or nil)
end

--- The user has seen the conflict and wants to go on. Asked again through the guard, as any write.
local function force(p, real, inst, approved, detail)
  if not guard.confirm(inst, "Deploy " .. p.name .. " and overwrite the changes", { detail = detail }) then
    return util.notify("Deploy cancelled.")
  end
  deploy(p, real, inst, approved)
end

deploy = function(p, real, inst, approved)
  local args = { "sdk", "deploy", real, "--instance", inst, "--json" }
  if approved then table.insert(args, "--force") end
  util.notify(("Building %s for %s. Confirm the install in the SN Utils helper tab when it asks."):format(p.name, inst))
  run("Deploy", p, args, function(ok, data, res)
    if ok then return deployed(p, inst, data, approved) end
    local details = type(data.details) == "table" and data.details or {}
    if data.code == "E_INSTANCE_CHANGED" then
      local changes = details.changes or {}
      show_list(("Not deployed: %s has changes this deploy would overwrite"):format(inst),
        { { "Changed on the instance", changes }, { "Only on the instance", details.instanceOnly } })
      local labels, pullable = {}, false
      for _, c in ipairs(changes) do
        labels[c.label or c.file or ""] = true
        if not c.generated then pullable = true end
      end
      local options = { "Cancel" }
      if pullable then table.insert(options, "Pull first") end
      table.insert(options, "Overwrite")
      vim.ui.select(options, { prompt = ("%s on %s:"):format(util.plural(#changes, "change"), inst) }, function(c)
        if c == "Pull first" then return M.pull(false, p.dir) end
        if c == "Overwrite" then force(p, real, inst, labels) end
      end)
    elseif data.code == "E_CONFIRM_REQUIRED" and details.checkFailed then
      vim.ui.select({ "Cancel", "Retry", "Deploy unchecked" }, { prompt = "The check for instance changes failed:" }, function(c)
        if c == "Retry" then
          if guard.confirm(inst, "Deploy " .. p.name) then deploy(p, real, inst) end
        elseif c == "Deploy unchecked" then
          force(p, real, inst, {}, "Changes on the instance could not be checked and may be overwritten.")
        end
      end)
    else
      sdk_error("Deploy", p, data, res)
    end
  end)
end

function M.deploy(dir)
  prepare("Deploy", dir, function(p, real, inst)
    if not guard.confirm(inst, ("Deploy %s (%s)"):format(p.name, p.scope)) then return util.warn("Not deployed.") end
    deploy(p, real, inst)
  end)
end

-- pull ---------------------------------------------------------------------------------------------

local function pull(p, real, inst, forced)
  local args = { "sdk", "pull", real, "--instance", inst, "--json" }
  if forced then table.insert(args, "--force") end
  util.notify(("Pulling %s from %s ..."):format(p.name, inst))
  run("Pull", p, args, function(ok, data, res)
    if not ok then
      local details = type(data.details) == "table" and data.details or {}
      if data.code == "E_CONFIRM_REQUIRED" and not forced then
        local files = details.uncommitted
        show_list("Not pulled: git can't bring these files back", { { "Uncommitted", files or { "the project is not in git" } } })
        vim.ui.select({ "Cancel", "Pull anyway" }, { prompt = "Local edits could be lost:" }, function(c)
          if c == "Pull anyway" then pull(p, real, inst, true) end
        end)
        return
      end
      return sdk_error("Pull", p, data, res)
    end
    set_choice(p.dir, nil)
    pcall(vim.cmd.checktime) -- modified buffers keep their text; Neovim warns about them
    local applied, qf = data.applied or {}, {}
    for _, f in ipairs(applied) do
      local rel = type(f) == "table" and f.path or f
      if type(rel) == "string" then table.insert(qf, { filename = p.dir .. "/" .. rel, text = type(f) == "table" and f.status or "pulled" }) end
    end
    if #qf > 0 then vim.fn.setqflist({}, " ", { title = "nowsync sdk pull", items = qf }) end
    if #(data.notPulled or {}) > 0 or #(data.notOnInstance or {}) > 0 then
      show_list("Pull finished, with exceptions",
        { { "Could not be converted to source", data.notPulled }, { "Not on the instance (kept locally)", data.notOnInstance } })
    end
    util.notify(#qf == 0 and (p.name .. " is up to date with " .. inst)
      or ("Pulled %s from %s. Listed in :copen; review with git diff."):format(util.plural(#qf, "file"), inst))
  end)
end

--- pull! skips the git check after asking.
function M.pull(bang, dir)
  prepare("Pull", dir, function(p, real, inst)
    if bang and vim.fn.confirm("Pull " .. p.name .. " even if local edits are not committed? They could be lost.",
      "&No\n&Yes", 1) ~= 2 then
      return
    end
    pull(p, real, inst, bang)
  end)
end

function M.preview(dir)
  prepare("Preview", dir, function(p, real, inst)
    run("Preview", p, { "sdk", "pull", real, "--instance", inst, "--dry-run", "--json" }, function(ok, data, res)
      if not ok then return sdk_error("Preview", p, data, res) end
      if #(data.changes or {}) == 0 then
        return util.notify("A pull would change no files. Records that can't be converted to source are not listed by a preview.")
      end
      show_list(("A pull from %s would change"):format(inst), { { "Files", data.changes } })
    end)
  end)
end

-- project panel ------------------------------------------------------------------------------------

--- Records in the last build: { type -> { { id, name } } }
local function built(project)
  local out = {}
  for _, f in ipairs(vim.fn.glob(project .. "/dist/app/update/*.xml", true, true)) do
    local tbl, id = vim.fs.basename(f):match("^(.+)_(%x+)%.xml$")
    if tbl and #id == 32 then
      local fields = require("nowsync.xml").record_fields(util.read_file(f) or "", tbl, id)
      out[tbl] = out[tbl] or {}
      table.insert(out[tbl], { id = id, name = fields and (fields.name or fields.sys_name) or id })
    end
  end
  return out
end

local function when(v)
  if type(v) == "number" then return os.date("%Y-%m-%d %H:%M", v > 1e11 and v / 1000 or v) end
  return v and tostring(v) or "never"
end

--- Seconds since the epoch of a stored time (ISO UTC text or a number).
local function epoch(v)
  if type(v) == "number" then return v > 1e11 and v / 1000 or v end
  local y, mo, d, h, mi, s = tostring(v or ""):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
  if not y then return nil end
  local t = os.time({ year = tonumber(y), month = tonumber(mo), day = tonumber(d), hour = tonumber(h), min = tonumber(mi),
    sec = tonumber(s), isdst = false })
  local utc = os.date("!*t", t)
  utc.isdst = false
  return t + os.difftime(t, os.time(utc))
end

local function changed_since(project, t)
  local out = {}
  local function walk(dir)
    for name, kind in vim.fs.dir(dir) do
      local f = dir .. "/" .. name
      if kind == "directory" and not SKIP[name] and name:sub(1, 1) ~= "." then
        walk(f)
      elseif kind == "file" and name:sub(1, 1) ~= "." then
        local st = vim.uv.fs_stat(f)
        if st and st.mtime.sec > t then table.insert(out, f) end
      end
    end
  end
  walk(project)
  table.sort(out)
  return out
end

function M.status()
  M.project(function(project)
    view.open("sdk", {
      render = function(add)
        local p = M.describe(project)
        add(("%s  %s  %s"):format(p.name, p.scope, p.version or ""), nil, "Title")
        view.hint(add, "<CR> open  D deploy  P pull  p preview  c check  i instance")
        if p.problem then add("Problem: " .. p.problem, nil, "DiagnosticError") end
        add("Folder       " .. project)
        add("SDK          " .. (p.sdk or "not installed"))
        add("Instance     " .. (target(p) or "not chosen") .. (choices()[util.path_key(project)] and "  (chosen here)" or ""))
        add("Last deploy  " .. when(p.deployed and p.deployed.deployedAt) .. (p.deployed and " to " .. tostring(p.deployed.instance) or ""))
        add("Last pull    " .. when(p.pulled and p.pulled.pulledAt) .. (p.pulled and " from " .. tostring(p.pulled.instance) or ""))
        local busy = running[util.path_key(project)]
        if busy then add(busy .. " is running", nil, "DiagnosticHint") end
        local t = p.deployed and epoch(p.deployed.deployedAt)
        if t then
          local files = changed_since(project, t)
          add(("Changed since the last deploy (%d)"):format(#files), nil, "Directory")
          for _, f in ipairs(files) do add("  " .. f:sub(#project + 2), { file = f }) end
        end
        local records = built(project)
        local types = vim.tbl_keys(records)
        table.sort(types)
        add("In the last build" .. (#types == 0 and ": nothing found" or ""), nil, "Directory")
        for _, tbl in ipairs(types) do
          for _, r in ipairs(records[tbl]) do add(("  %-28s %s"):format(tbl, r.name), { tbl = tbl, id = r.id, inst = target(p) }) end
        end
      end,
      keys = {
        ["<CR>"] = { function(it)
          if not it then return end
          if it.file then return view.edit(it.file) end
          if not it.inst then return util.warn("Choose an instance first (i).") end
          vim.ui.open(("%s/%s.do?sys_id=%s"):format(instance.url(it.inst), it.tbl, it.id))
        end, "open the file / record" },
        D = { function() vim.cmd.close() M.deploy(project) end, "deploy" },
        P = { function() vim.cmd.close() M.pull(false, project) end, "pull" },
        p = { function() vim.cmd.close() M.preview(project) end, "preview a pull" },
        c = { function() M.check(project) end, "list changes made on the instance" },
        i = { function() M.choose(project, nil, function() view.refresh("sdk") end) end, "choose the instance" },
        R = { function() view.refresh("sdk") end, "redraw" },
      },
    })
  end)
end

-- changes on the instance --------------------------------------------------------------------------

local function dismissed_file() return vim.fs.joinpath(vim.fn.stdpath("state"), "nowsync", "sdk-dismissed.json") end

local function plain(v)
  if type(v) == "table" then v = v.value end
  return v == nil and "" or tostring(v):gsub("\r\n", "\n")
end

--- Table name and sys_id come from the instance or a generated file, and go into paths, addresses and arguments.
local function is_record(tbl, id)
  if type(tbl) == "string" and tbl:match("^[%w_]+$") and path.valid_id(id) then return true end
  util.warn("Not a table name and sys_id: " .. tostring(tbl) .. " " .. tostring(id))
  return false
end

--- One record on the instance against the last build. Reads only.
function M.compare_record(project, inst, tbl, id)
  if not is_record(tbl, id) then return end
  local file = ("%s/dist/app/update/%s_%s.xml"):format(project, tbl, id)
  local text = util.read_file(file)
  if not text then return util.warn("This record is not in the last build of the app.") end
  local mine, err = require("nowsync.xml").record_fields(text, tbl, id)
  if not mine then return util.warn("The build file can't be read: " .. err) end
  util.snu({ "record", "get", tbl, id, "--instance", inst, "--json" }, {}, function(ok, data, res)
    if not ok then return errors.notify("Reading the record", data, res) end
    local theirs = type(data) == "table" and type(data.record) == "table" and data.record or {}
    local names = {}
    for k, v in pairs(mine) do
      -- a field that did not come back may be hidden by an ACL; that is not a difference
      if v and not k:match("^sys_") and theirs[k] ~= nil and plain(v) ~= plain(theirs[k]) then table.insert(names, k) end
    end
    table.sort(names)
    if #names == 0 then return util.notify("No difference between the last build and " .. inst .. ".") end
    view.open("sdk-compare", {
      render = function(add)
        add(("%s %s: last build and %s differ"):format(tbl, mine.name or mine.sys_name or id, inst), nil, "Title")
        view.hint(add, "<CR> compare the field")
        for _, k in ipairs(names) do add("  " .. k, { field = k }) end
      end,
      keys = { ["<CR>"] = { function(it)
        if it then
          require("nowsync.diff").texts(plain(theirs[it.field]), plain(mine[it.field]), inst .. " " .. it.field,
            "build " .. it.field, "text")
        end
      end, "compare the field" } },
    })
  end)
end

--- Records of the app that changed on the instance after the last deploy or pull. Reads only.
function M.check(dir)
  local function go(project)
    local p = M.describe(project)
    local inst = target(p)
    local function since(mark, at) return mark and mark.instance == inst and epoch(mark[at]) or nil end
    local t = math.max(since(p.deployed, "deployedAt") or 0, since(p.pulled, "pulledAt") or 0)
    if t == 0 then return util.warn(p.name .. " was never deployed to or pulled from " .. (inst or "an instance") .. " here.") end
    if not p.scope:match("^%w[%w_]*$") then return util.warn("now.config.json has no usable scope.") end
    -- a day earlier: the instance reads times in a query in the user's time zone
    local query = ("sys_scope.scope=%s^sys_updated_on>=%s^ORDERBYDESCsys_updated_on"):format(p.scope,
      os.date("!%Y-%m-%d %H:%M:%S", t - 86400))
    util.snu({ "query", "sys_metadata", query, "--fields", "sys_id,sys_class_name,sys_name,sys_updated_on,sys_updated_by",
      "--limit", "500", "--no-links", "--instance", inst, "--json" }, {}, function(ok, data, res)
      if not ok then return errors.notify("Checking for changes", data, res) end
      local key = project .. "|" .. inst .. "|"
      local rows = vim.tbl_filter(function(r)
        local at = epoch((plain(r.sys_updated_on):gsub(" ", "T")))
        return path.valid_id(r.sys_id) and at and at > t
      end, type(data) == "table" and data.records or {})
      view.open("sdk-check", {
        render = function(add)
          local hidden = util.read_json(dismissed_file()) or {}
          local left = vim.tbl_filter(function(r) return hidden[key .. r.sys_id] ~= plain(r.sys_updated_on) end, rows)
          add(("%s on %s: %s since %s"):format(p.name, inst, util.plural(#left, "change"), when(t)), nil, "Title")
          view.hint(add, "<CR> open  c compare with the build  d hide  P pull")
          if type(data) == "table" and data.more then add("Only the newest 500 records were read.", nil, "DiagnosticWarn") end
          for _, r in ipairs(left) do
            add(("  %-28s %-40s %s  %s"):format(plain(r.sys_class_name), plain(r.sys_name), plain(r.sys_updated_on),
              plain(r.sys_updated_by)), r)
          end
          add("Times are the instance's (UTC). A computer clock that is off by minutes can hide or add records.", nil, "Comment")
        end,
        keys = {
          ["<CR>"] = { function(r)
            if not r or not is_record(plain(r.sys_class_name), r.sys_id) then return end
            vim.ui.open(("%s/%s.do?sys_id=%s"):format(instance.url(inst), plain(r.sys_class_name), r.sys_id))
          end, "open the record" },
          c = { function(r) if r then M.compare_record(project, inst, plain(r.sys_class_name), r.sys_id) end end,
            "compare with the last build" },
          d = { function(r)
            if not r then return end
            local hidden = util.read_json(dismissed_file()) or {}
            hidden[key .. r.sys_id] = plain(r.sys_updated_on)
            util.write_file(dismissed_file(), util.encode_map(hidden), true)
            view.refresh("sdk-check")
          end, "hide until it changes again" },
          P = { function() vim.cmd.close() M.pull(false, project) end, "pull the changes into the source" },
          R = { function() M.check(project) end, "check again" },
        },
      })
    end)
  end
  if dir then go(dir) else M.project(go) end
end

--- cb(project, inst, table, sys_id) for the Now.ID['...'] key on the current line, from the last build.
local function record_here(cb)
  local line = vim.api.nvim_get_current_line()
  local key = line:match("Now%.ID%[%s*['\"]([^'\"]+)['\"]")
  if not key then return util.warn("No Now.ID['...'] on this line.") end
  M.project(function(project)
    local p = M.describe(project)
    local keys = vim.fs.find("keys.ts", { path = project .. "/src", type = "file" })[1]
    local text = keys and util.read_file(keys) or ""
    local at = text:find("['\"]?" .. vim.pesc(key) .. "['\"]?%s*:%s*{")
    local block = at and text:sub(at):match("{.-}") or ""
    local tbl, id = block:match("table%s*:%s*['\"]([%w_]+)['\"]"), block:match("id%s*:%s*['\"](%x+)['\"]")
    if not tbl or not id then return util.warn(("'%s' is not in the generated keys.ts; build the app first."):format(key)) end
    with_target(p, function(inst) cb(project, inst, tbl, id) end)
  end)
end

function M.open_record()
  record_here(function(_, inst, tbl, id) vim.ui.open(("%s/%s.do?sys_id=%s"):format(instance.url(inst), tbl, id)) end)
end

local ACTIONS = {
  deploy = function() M.deploy() end,
  pull = function() M.pull() end,
  ["pull!"] = function() M.pull(true) end,
  preview = function() M.preview() end,
  status = function() M.status() end,
  check = function() M.check() end,
  compare = function() record_here(M.compare_record) end,
  open = function() M.open_record() end,
  instance = function(args) M.project(function(p) M.choose(p, args[2]) end) end,
}
M.actions = vim.tbl_keys(ACTIONS)

function M.command(args)
  local fn = ACTIONS[args[1] or "status"]
  if not fn then return util.warn("Usage: :NowSync sdk " .. table.concat(vim.fn.sort(M.actions), "|")) end
  fn(args)
end

return M
