-- Pending Saves: every push goes through here.
--
-- Entry states
--   pending      changed outside the editor; waits for a manual sync or the sync_delay timer
--   held         only a user action sends it
--   new          no sys_id yet; needs :NowSync create
--   waiting      confirmed, but its record has another request in flight
--   syncing      sent, no answer yet
--   approval     waiting for approval in the SN Utils helper tab
--   changed      an earlier version was saved, the file has changed since
--   failed / unconfirmed   see errors.lua
--
-- Rules: one request in flight per record; the bytes that were on disk when the user confirmed are the
-- bytes that are sent; only pending/changed entries that are not held may be sent by the timer, and only
-- to instances that pass safe_instance_patterns.
local util = require("nowsync.util")
local path = require("nowsync.path")
local errors = require("nowsync.errors")
local guard = require("nowsync.guard")
local known = require("nowsync.known")

local M = { paused = false, deadline = nil }

local entries = {} -- file -> entry
local inflight = {} -- record key -> number of files being sent
local timer

local IN_FLIGHT = { syncing = true, approval = true }

local function cfg() return require("nowsync.config").options end

local function state_file() return vim.fs.joinpath(vim.fn.stdpath("state"), "nowsync", "queue.json") end

-- The list on disk follows every change, so a crash loses nothing. Other running Neovims keep their own
-- entries in the same file; `session` tells them apart.
local pid = vim.uv.os_getpid()
local function new_session() return ("%d-%s"):format(pid, tostring(vim.uv.hrtime())) end
local session = new_session()
local dirty = false

--- Write this session's entries (paths and reasons only). drop = files to forget from ended sessions.
local function save_state(drop)
  dirty = false
  local saved, new = util.read_json(state_file()) or {}, {}
  for f, s in pairs(saved) do
    local mine = type(s) == "table" and s.session == session
    if not mine and not (drop and drop[f]) then new[f] = s end
  end
  for f, e in pairs(entries) do
    local sent = IN_FLIGHT[e.state] or e.state == "waiting"
    new[f] = {
      reason = sent and "Neovim closed before the instance answered; check the record" or e.reason or "not pushed yet",
      disconnected = e.state == "held" and e.disconnected and true or nil,
      pid = pid,
      session = session,
    }
  end
  if vim.deep_equal(saved, new) then return end
  if not next(new) then
    os.remove(state_file())
  elseif not util.write_file(state_file(), vim.json.encode(new), true) then
    util.error("The queue can't be saved to " .. state_file())
  end
end

local function changed()
  if not dirty then -- one write for all changes of this event-loop turn
    dirty = true
    vim.schedule(function()
      if dirty then save_state() end
    end)
  end
  vim.schedule(function()
    pcall(vim.api.nvim_exec_autocmds, "User", { pattern = "NowSyncQueue", modeline = false })
  end)
  require("nowsync.status").redraw()
end

function M.get(file) return entries[vim.fs.normalize(file)] end

--- Entries sorted by path.
function M.list()
  local out = vim.tbl_values(entries)
  table.sort(out, function(a, b) return a.file < b.file end)
  return out
end

function M.counts()
  local c = { total = 0, waiting = 0, syncing = 0, failed = 0, unconfirmed = 0 }
  for _, e in pairs(entries) do
    c.total = c.total + 1
    if IN_FLIGHT[e.state] or e.state == "waiting" then
      c.syncing = c.syncing + 1
    elseif c[e.state] and e.state ~= "waiting" then
      c[e.state] = c[e.state] + 1
    else
      c.waiting = c.waiting + 1
    end
  end
  return c
end

-- sync_delay timer ---------------------------------------------------------------------------------

local function stop_timer()
  if timer then
    timer:stop()
    if not timer:is_closing() then timer:close() end
    timer = nil
  end
  M.deadline = nil
end

local function auto_ready()
  local files = {}
  for f, e in pairs(entries) do
    if (e.state == "pending" or e.state == "changed") and not e.held then table.insert(files, f) end
  end
  return files
end

--- Start the auto-sync countdown when there is something it may send. restart = a new change arrived.
function M.arm(restart)
  local delay = tonumber(cfg().sync_delay) or 0
  if delay <= 0 or M.paused or #auto_ready() == 0 then return stop_timer() end
  if timer and not restart then return end
  stop_timer()
  M.deadline = vim.uv.now() + delay * 1000
  timer = assert(vim.uv.new_timer())
  timer:start(math.floor(delay * 1000), 0, vim.schedule_wrap(function()
    stop_timer()
    M.sync(auto_ready(), { auto = true })
  end))
end

function M.pause()
  M.paused = true
  stop_timer()
  changed()
end

function M.resume()
  M.paused = false
  M.arm(true)
  changed()
end

-- adding and removing ------------------------------------------------------------------------------

--- Put a file in the queue without sending it. opts: { held, reason }
function M.add(file, opts)
  opts = opts or {}
  file = vim.fs.normalize(file)
  local info = path.parse(file)
  if not info then return nil end
  local held, reason = opts.held and true or false, opts.reason
  if not held and not path.is_safe_instance(info.instance) then
    held, reason = true, "not a dev/test instance: needs your confirmation"
  end
  local e = entries[file]
  if e and e.held and not held then held, reason = true, e.reason end -- only the user releases a held file
  if e and (IN_FLIGHT[e.state] or e.state == "waiting") then
    e.held, e.later_reason = held, reason -- settle() compares contents and keeps the file if it differs
    e.content = util.read_file(file) or e.content
  else
    e = e or { file = file }
    if opts.held then e.disconnected, e.offered, e.question = nil, nil, nil end
    if opts.disconnected then e.disconnected = {} end
    e.info, e.held, e.reason = info, held, reason
    e.state = not path.sys_id(info) and "new" or (held and "held" or "pending")
    if e.state == "new" then e.held, e.reason = true, "no sys_id: :NowSync create makes the record" end
    e.content = util.read_file(file)
    entries[file] = e
  end
  M.arm(true)
  changed()
  return e
end

--- Forget a file without touching it. Refused while it is being sent.
function M.remove(file)
  file = vim.fs.normalize(file)
  local e = entries[file]
  if not e then return true end
  if IN_FLIGHT[e.state] then
    util.warn("Still waiting for the instance to answer; can't remove " .. path.label(e.info) .. " yet.")
    return false
  end
  entries[file] = nil
  M.arm()
  changed()
  return true
end

--- Empty the queue. Answers to requests that are still in flight are ignored afterwards.
function M.clear()
  entries = {}
  stop_timer()
  changed()
end

--- Drop entries that turned out to need nothing: "new" files that have since been mapped.
function M.recheck_new()
  for f, e in pairs(entries) do
    if e.state == "new" and path.sys_id(e.info) then entries[f] = nil end
  end
  changed()
end

-- sending ------------------------------------------------------------------------------------------

local function record_key(info, sys_id) return table.concat({ info.instance, info.table, sys_id }, "|") end

--- Compare a value the instance returned with the text that was sent.
local function same_text(got, text)
  if type(got) == "table" then got = got.value end
  if type(got) == "number" or type(got) == "boolean" then got = tostring(got) end
  return type(got) == "string" and got:gsub("\r\n", "\n") == text:gsub("\r\n", "\n")
end

local dispatch

--- One file of a sync request is finished (or was replaced by a newer save).
local function run_step(run, result)
  run.left = run.left - 1
  if result then run[result] = run[result] + 1 end
  if run.left == 0 and run.quiet then
    util.notify(("Pushed %s%s"):format(util.plural(run.ok, "file"),
      run.bad > 0 and ("; %d not pushed, see :NowSync queue"):format(run.bad) or ""),
      run.bad > 0 and vim.log.levels.WARN or nil)
  end
end

--- Finish one request. outcome: { state = "ok"|"failed"|"held"|"unconfirmed", text, code }
local function settle(key, batch, outcome, partial)
  if not partial then inflight[key] = nil end
  local labels, quiet, pushed = {}, batch[1].sent.run.quiet, nil
  for _, e in ipairs(batch) do
    local sent = e.sent
    e.sent = nil
    run_step(sent.run, outcome.state == "ok" and "ok" or "bad")
    table.insert(labels, path.label(e.info))
    if outcome.state == "ok" then
      known.synced(e.file, sent.hash, sent.content, sent.sys_id)
      pushed = pushed or { e.info, sent.sys_id, e.file }
    end
    if entries[e.file] == e then -- otherwise the queue was cleared meanwhile
      if outcome.state == "ok" then
        if e.job and e.job.hash == sent.hash then
          run_step(e.job.run, "ok")
          e.job = nil
        end
        local disk = util.read_file(e.file)
        if e.job then
          e.state = "waiting"
        elseif disk and util.hash(disk) ~= sent.hash then
          e.state, e.content = "changed", disk
          if e.held == nil then e.held = true end
          e.reason = e.later_reason or "changed after it was sent"
        else
          entries[e.file] = nil
        end
      else
        e.reason = outcome.text
        if outcome.disconnected or (outcome.state == "held" and not outcome.check) then
          e.disconnected = {}
          if e.later_reason then e.disconnected, e.reason = nil, e.later_reason end
        end
        e.held = true
        e.content = util.read_file(e.file) or e.content
        if e.job and outcome.state == "held" and not outcome.selection then
          run_step(e.job.run, "bad")
          e.job = nil
        end
        e.state = e.job and "waiting" or outcome.state
      end
      e.later_reason = nil
    end
  end

  local what = table.concat(labels, ", ")
  local inst = batch[1].info.instance
  if outcome.state == "ok" then
    if not quiet then util.notify(("Pushed %s -> %s%s"):format(what, inst, outcome.text or "")) end
    if pushed then require("nowsync.browser").pushed(unpack(pushed)) end
  elseif outcome.check then
    if not quiet then util.warn(what .. ": " .. outcome.text .. " See :NowSync queue.") end
  else
    M.paused = M.paused or (tonumber(cfg().sync_delay) or 0) > 0
    if outcome.state == "held" then
      util.error(("Not pushed: %s Then :NowSync push"):format(outcome.text))
    elseif outcome.state == "unconfirmed" then
      util.warn(("Push of %s to %s is not confirmed: %s. Check the record before pushing again."):format(what, inst,
        outcome.text))
    else
      util.error(("Push failed%s: %s: %s"):format(outcome.code and " (" .. outcome.code .. ")" or "", what, outcome.text))
    end
  end
  if not partial then dispatch() end
  M.arm()
  changed()
end

--- Check a success result against what was sent. Exit code 0 alone proves nothing: snu 0.6.9 answers a
--- single field with verified = true and `persisted`, several fields with `persisted` only.
function M.verify(data, batch)
  local function unconfirmed(text) return { state = "unconfirmed", text = text } end
  if type(data) ~= "table" or not next(data) then return unconfirmed("snu gave no result") end
  if data.success == false or data.verified == false then
    return unconfirmed("snu reports that the saved value was not verified")
  end
  local persisted = type(data.persisted) == "table" and data.persisted or {}
  for _, e in ipairs(batch) do
    local got = persisted[e.info.field]
    if got == nil then
      -- JSON null and a missing field look the same here; only snu's own check settles it
      if data.verified ~= true then return unconfirmed("the instance did not return " .. e.info.field) end
    elseif not same_text(got, e.sent.content) then
      return unconfirmed("the instance returned a different value for " .. e.info.field)
    end
  end
  local text = ""
  if type(data.warnings) == "table" and #data.warnings > 0 then
    text = text .. "\n" .. table.concat(vim.tbl_map(tostring, data.warnings), "\n")
  end
  return { state = "ok", text = text }
end

local function write(key, batch)
  local info, sys_id = batch[1].info, batch[1].sent.sys_id
  local args, stdin
  if #batch == 1 then
    args, stdin = { "record", "update", info.table, sys_id, info.field }, batch[1].sent.content
  else
    local fields = {}
    for _, e in ipairs(batch) do fields[e.info.field] = e.sent.content end
    args, stdin = { "record", "update-batch", info.table, sys_id }, vim.json.encode(fields)
  end
  vim.list_extend(args, { "--instance", info.instance, "--json" })

  local function done(ok, data, res)
    settle(key, batch, ok and M.verify(data, batch) or errors.describe(data, res, { write = true }))
  end
  util.snu(args, { cwd = cfg().root, stdin = stdin, background = batch[1].sent.run.auto }, function(ok, data, res)
    local e = not ok and errors.describe(data, res, { write = true })
    if not e or e.state ~= "approval" then return done(ok, data, res) end
    for _, it in ipairs(batch) do
      it.state, it.reason, it.review_id = "approval", e.text, e.review_id
    end
    util.warn(("Push of %s is %s."):format(path.label(info), e.text))
    changed()
    errors.await_review(e.review_id, done)
  end)
end

local function interactive(e)
  return e.sent.run.interactive and entries[e.file] == e and not M.exiting
end

-- Compare first so unchanged fields never need an update-set decision.
local function send(key, batch, reason, held, done)
  local function compared(outcomes)
    local pending = {}
    for _, e in ipairs(batch) do
      local j, outcome = e.sent, outcomes[e]
      if entries[e.file] ~= e then
        outcome = { state = "held", check = true, text = "Queue cleared" }
      elseif reason and (not outcome or outcome.conflict) then
        -- A conflict can be shown from this read. Overwrite still checks again.
        j.conflict = outcome
        outcome = { state = "held", check = true, selection = true, text = reason }
      end
      if outcome then
        local ask = outcome.conflict and interactive(e)
        settle(key, { e }, outcome, true)
        if outcome.selection and not j.run.auto and not e.job then
          e.question = j
          table.insert(held, j)
        elseif ask then
          e.question = outcome
          require("nowsync.conflict").ask(e, outcome, function(version)
            M.sync({ e.file }, { approved = version, async = true })
          end, function() return entries[e.file] == e and e.state == "held" and e.question == outcome end)
        end
      else
        table.insert(pending, e)
      end
    end
    if #pending > 0 then
      write(key, pending)
    else
      inflight[key] = nil
    end
    done(#pending == 0)
  end
  if not cfg().conflict_check then return compared({}) end
  if #batch == 1 and batch[1].sent.conflict then
    return compared({ [batch[1]] = batch[1].sent.conflict })
  end
  require("nowsync.conflict").check(batch, compared)
end

local function enqueue(jobs, run)
  run.left = run.left + #jobs
  for _, j in ipairs(jobs) do
    j.run = run
    local e = entries[j.file] or { file = j.file }
    e.disconnected, e.offered, e.question = nil, nil, nil
    e.info, e.content = j.info, j.content
    if e.job then run_step(e.job.run) end -- a newer save replaces one that was still waiting
    e.job = j
    if not IN_FLIGHT[e.state] then e.state = "waiting" end
    entries[j.file] = e
  end
end

-- Only the original snapshots still held for this question can resume.
local function resume(jobs, run)
  local pending = {}
  for _, j in ipairs(jobs) do
    local e = entries[j.file]
    if e and e.state == "held" and e.question == j and path.sys_id(j.info) == j.sys_id then
      table.insert(pending, j)
    end
  end
  if #pending == 0 then return end
  enqueue(pending, { left = 0, ok = 0, bad = 0, quiet = run.quiet, interactive = run.interactive })
  dispatch()
  changed()
end

-- Lock the records while reading the browser selection once for this instance.
local function check(inst, groups)
  local jobs = {}
  for key, batch in pairs(groups) do
    inflight[key] = true
    for _, e in ipairs(batch) do
      e.sent, e.job, e.state, e.reason, e.held = e.job, nil, "syncing", nil, nil
      table.insert(jobs, e.sent)
    end
  end
  local current = require("nowsync.current")
  local function ready(s)
    local reason = s and current.reason(inst, s, jobs)
    local held, left = {}, vim.tbl_count(groups)
    local function done(unlocked)
      left = left - 1
      if unlocked then dispatch() end
      if left > 0 or not next(held) or M.exiting then return end
      current.ask(inst, s, reason, function()
        for _, j in ipairs(held) do
          local e = entries[j.file]
          if e and e.state == "held" and e.question == j then return true end
        end
      end, function()
        for _, j in ipairs(held) do j.checked = s end
        resume(held, held[1].run)
      end)
    end
    for key, batch in pairs(groups) do send(key, batch, reason, held, done) end
  end
  if not cfg().update_set_check then return ready() end
  if jobs[1].checked and current.unchanged(inst, jobs[1].checked) then return ready(jobs[1].checked) end
  current.refresh(inst, ready)
end

dispatch = function()
  local groups = {}
  for _, e in ipairs(M.list()) do
    if e.state == "waiting" and e.job then
      local key = record_key(e.info, e.job.sys_id)
      if not inflight[key] then
        local inst = e.info.instance
        groups[inst] = groups[inst] or {}
        groups[inst][key] = groups[inst][key] or {}
        table.insert(groups[inst][key], e)
      end
    end
  end
  for inst, batches in pairs(groups) do check(inst, batches) end
end

--- Send files. The content is read now, before any prompt, and exactly that content is sent.
--- opts: { auto = called by the timer; never prompts and skips instances that would need one,
---         approved = instance version the user agreed to overwrite }
--- @return boolean true when something was accepted for sending
function M.sync(files, opts)
  opts = opts or {}
  local by_instance, order, taken = {}, {}, {}

  local function hold(file, info, state, reason)
    local e = entries[file] or { file = file }
    if IN_FLIGHT[e.state] or e.state == "waiting" then return end
    e.disconnected, e.offered, e.question = nil, nil, nil
    e.info, e.state, e.held, e.reason, e.content = info, state, true, reason, util.read_file(file)
    entries[file] = e
  end

  for _, file in ipairs(files) do
    file = vim.fs.normalize(file)
    local info, why = path.parse(file)
    if not info then
      util.warn(why or ("Not a synced ServiceNow file: " .. file))
    elseif path.is_variable(info) then
      util.warn("Flow variable fields can't be pushed from Neovim; edit them in the browser.")
      if entries[file] then hold(file, info, "held", "flow variable: snu has no command for it") end
    else
      local sys_id, content = path.sys_id(info), util.read_file(file)
      if not content then
        util.warn("File not found: " .. file)
        entries[file] = nil
      elseif not sys_id then
        hold(file, info, "new", "no sys_id: :NowSync create makes the record")
        util.error(("No sys_id for '%s' in %s. Pull it or send it from the browser first, or use :NowSync create."):format(
          info.name, info.map))
      else
        local field_key = record_key(info, sys_id) .. "|" .. info.field
        if taken[field_key] and taken[field_key] ~= content then
          hold(file, info, "failed", "another local file has different content for the same field")
          util.error("Two local files hold different content for " .. path.label(info) .. "; push the right one alone.")
        elseif not taken[field_key] then
          taken[field_key] = content
          if not by_instance[info.instance] then
            by_instance[info.instance] = {}
            table.insert(order, info.instance)
          end
          table.insert(by_instance[info.instance],
            { file = file, info = info, sys_id = sys_id, content = content, hash = util.hash(content),
              approved = opts.approved })
        elseif entries[file] then
          entries[file] = nil -- same content under a second file name
        end
      end
    end
  end

  local silent = opts.auto or opts.quitting or M.exiting
  local run = { auto = silent, left = 0, ok = 0, bad = 0, quiet = #files > 1, interactive = #files == 1 and not silent }
  local accepted = false
  for _, inst in ipairs(order) do
    local jobs = by_instance[inst]
    local allowed
    if opts.auto or M.exiting then -- a typed :wq still gets the production question, before anything closes
      allowed = path.is_safe_instance(inst)
    else
      local names = vim.tbl_map(function(j) return path.label(j.info) end, vim.list_slice(jobs, 1, 10))
      local function retry() resume(jobs, run) end
      allowed = guard.confirm(inst, #jobs == 1 and "Push " .. names[1] or "Push " .. #jobs .. " files",
        { accept = opts.async and retry or nil,
          detail = #jobs > 1 and table.concat(names, "\n") .. (#jobs > 10 and "\n..." or "") or nil })
    end
    if not allowed then
      for _, j in ipairs(jobs) do
        hold(j.file, j.info, "held", "not confirmed for " .. inst)
        if opts.async then entries[j.file].question = j end
      end
      if not opts.auto and not opts.async then util.warn("Not pushed (saved locally only).") end
    else
      accepted = true
      enqueue(jobs, run)
    end
  end
  dispatch()
  M.arm()
  changed()
  return accepted
end

--- Everything, held files included.
function M.sync_all()
  local files = {}
  for _, e in ipairs(M.list()) do
    if e.state ~= "new" and not IN_FLIGHT[e.state] and e.state ~= "waiting" then table.insert(files, e.file) end
  end
  if #files == 0 then return util.notify("Nothing to sync.") end
  return M.sync(files)
end

function M.busy()
  for _, e in pairs(entries) do
    if e.state == "syncing" or e.state == "waiting" then return true end
  end
  return false
end

-- across sessions ----------------------------------------------------------------------------------

--- Write the list now instead of at the end of this event-loop turn.
function M.persist() save_state() end

--- True when the Neovim that wrote this saved entry is still running; it looks after the entry itself.
local function owner_alive(s)
  local id = type(s) == "table" and tonumber(s.pid)
  if not id or id == pid then return false end
  local ok, ret = pcall(vim.uv.kill, id, 0)
  if not ok or ret ~= 0 then return false end
  local readable, proc = pcall(vim.api.nvim_get_proc, id)
  if not readable then return true end
  return type(proc) == "table" and tostring(proc.name):find("nvim", 1, true) ~= nil -- else: the id was reused
end

--- Take over files left by an earlier session. They come back held.
function M.restore()
  local saved = util.read_json(state_file())
  if not saved then return end
  local drop, n = {}, 0
  for f, s in pairs(saved) do
    local reason = type(s) == "table" and s.reason or s -- older versions stored a plain string
    if not (type(s) == "table" and s.session == session or owner_alive(s)) then
      if path.parse(f) and vim.uv.fs_stat(f) then
        if not entries[f] then
          M.add(f, { held = true, reason = tostring(reason), disconnected = type(s) == "table" and s.disconnected })
        end
        drop[f] = true -- saved again below as an entry of this session
        n = n + 1
      elseif vim.startswith(f, cfg().root .. "/") then
        drop[f] = true -- the file is gone; files of other workspaces are kept
      end
    end
  end
  save_state(drop)
  if n > 0 then util.notify(util.plural(n, "file") .. " not pushed in an earlier session: :NowSync queue") end
end

--- Forget everything in memory. The saved list stays.
function M.teardown()
  if dirty then save_state() end
  entries, inflight = {}, {}
  session = new_session()
  stop_timer()
end

return M
