local path = require("nowsync.path")
local js = require("nowsync.lint_js")
local api = vim.api
local M = { ns = api.nvim_create_namespace("nowsync.lint") }

local clients = {
  sys_script_client = true, catalog_script_client = true, sys_ui_script = true,
  sys_ui_policy = true, catalog_ui_policy = true,
}

local function client(info)
  return clients[info.table] or info.field == "client_script" or info.field == "script_client"
    or (info.field == "link" and path.FOLDER_TABLES[info.table])
end

-- Only follow simple, unambiguous local bindings.
local declarations = { var = true, let = true, const = true }
local filters = { addQuery = true, addEncodedQuery = true, addActiveQuery = true,
  addNullQuery = true, addNotNullQuery = true }

local function method_at(w, ends, i)
  if w[i + 1] == "." and w[i + 3] == "(" and ends[i + 3] then return w[i + 2] end
end

-- Innermost function of every token, so that `var gr` in one function is not mixed up with the next one.
local function scopes(w, ends)
  local owner, parent, opens, cur = {}, {}, {}, 0
  for i, name in ipairs(w) do
    while cur ~= 0 and i > ends[cur] do cur = parent[cur] end
    if name == "function" then
      local p = w[i + 1] == "(" and i + 1 or i + 2
      local body = w[p] == "(" and ends[p] and ends[p] + 1
      if body and w[body] == "{" and ends[body] then opens[body] = true end
    end
    if opens[i] then parent[i], cur = cur, i end
    owner[i] = cur
  end
  return owner, parent
end

--- Returns a lookup: the record that name `i` refers to, or nil when there is none or it is ambiguous.
local function records(w, ends)
  local owner, parent = scopes(w, ends)
  local found = {}
  local function resolve(i)
    local s = owner[i]
    while s do
      local r = found[s] and found[s][w[i]]
      if r then return r end
      s = parent[s]
    end
  end
  for i, name in ipairs(w) do
    if declarations[w[i - 1]] and w[i + 1] == "=" and w[i + 2] == "new"
      and w[i + 3] == "GlideRecord" and w[i + 4] == "(" and ends[i + 4] then
      local s = owner[i]
      found[s] = found[s] or {}
      found[s][name] = { start = i }
    end
  end
  for i in ipairs(w) do
    local r = w[i - 1] ~= "." and resolve(i)
    if r and i ~= r.start then
      local method = method_at(w, ends, i)
      if w[i + 1] ~= "." or i < r.start then
        r.unsure = true
      elseif method == "query" and w[i + 4] == ")" and not r.query then
        r.query = i
      elseif method == "getRowCount" and w[i + 4] == ")" and r.query then
        r.count = i
      elseif not filters[method] or r.query then
        r.other = true
      end
    end
  end
  return function(i)
    local r = resolve(i)
    return r and not r.unsure and r or nil
  end
end

local function body_end(w, ends, pos, start)
  if w[start] == "{" then return ends[start] end
  local i = start
  while w[i] and w[i] ~= "}" and w[i] ~= "{" do
    if pos[i][1] ~= pos[start][1] then return end
    if w[i] == ";" then return i end
    i = (ends[i] or i) + 1
  end
end

function M.check(source, info, rules)
  local w, pos, ends, ignore = js.tokens(source)
  local out, record = {}, records(w, ends)
  local function report(i, code, message, warn)
    if type(rules) == "table" and rules[code] == false then return end
    local row, col = unpack(pos[i])
    for line = row - 1, row do
      if ignore[line] == true or ignore[line] == code then return end
    end
    out[#out + 1] = {
      lnum = row, col = col, end_col = col + #w[i], source = "nowsync", code = code, message = message,
      severity = warn and vim.diagnostic.severity.WARN or vim.diagnostic.severity.HINT,
    }
  end

  local is_client = client(info)
  local loops, until_loop, skip = {}, 0, 0
  for i, name in ipairs(w) do
    local body
    if name == "do" then
      body = i + 1
    elseif (name == "for" or name == "while") and w[i + 1] == "(" and ends[i + 1] then
      body = ends[i + 1] + 1
    end
    if body then loops[body] = body_end(w, ends, pos, body) end
    until_loop = math.max(until_loop, loops[i] or 0)
    if i <= until_loop and (name == "function" or name == "=>") then
      skip = until_loop -- a callback may run later
    end

    local method = method_at(w, ends, i)
    if #name == 34 and name:match("^[`'\"]%x+[`'\"]$") then
      report(i, "sys-id", "Avoid a hardcoded sys_id. Consider a system property.")
    elseif is_client and name == "GlideRecord" and w[i - 1] == "new" and w[i + 1] == "(" and ends[i + 1] then
      report(i, "client-sync", "Use asynchronous GlideAjax instead of client GlideRecord.", true)
    elseif is_client and name == "getXMLWait" and w[i - 1] == "." and w[i + 1] == "(" and ends[i + 1] then
      report(i, "client-sync", "getXMLWait blocks the browser. Use getXML with a callback.", true)
    elseif method and w[i - 1] ~= "." then
      if name == "current" and method == "update" and info.table == "sys_script" then
        report(i, "current-update", "current.update() can trigger this business rule again.", true)
      elseif (name == "gs" and (method == "log" or method == "print")) or (name == "console" and method == "log") then
        report(i, "debug-log", "Remove leftover " .. name .. "." .. method .. " logging.")
      elseif not is_client and record(i) then
        local r = record(i)
        if r.count == i and not r.other then
          report(i + 2, "row-count", "Use GlideAggregate COUNT when only the count is needed.")
        elseif i <= until_loop and i > skip and (method == "query" or method == "get") then
          report(i + 2, "loop-query", "Consider moving this GlideRecord lookup outside the loop.", true)
        end
      end
    end
  end
  return out
end

local enabled, rules, root
local pending, active = {}, {}

local function cancel(buf)
  local timer = pending[buf]
  pending[buf] = nil
  if timer and not timer:is_closing() then timer:close() end
end

local function schedule(buf)
  cancel(buf)
  if not enabled or not api.nvim_buf_is_loaded(buf) then return end
  local file = api.nvim_buf_get_name(buf)
  if vim.bo[buf].buftype ~= "" or not file:match("%.js$") then return end
  if not vim.startswith(require("nowsync.util").normalize(file), root) then return end
  local timer
  timer = vim.defer_fn(function()
    if pending[buf] ~= timer then return end
    pending[buf] = nil
    if not api.nvim_buf_is_loaded(buf) or api.nvim_buf_get_name(buf) ~= file then return end
    local info = vim.bo[buf].buftype == "" and path.parse(file)
    if not info or path.is_variable(info) then
      if active[buf] then vim.diagnostic.reset(M.ns, buf) end
      active[buf] = nil
      return
    end
    active[buf] = true
    local source = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    vim.diagnostic.set(M.ns, buf, M.check(source, info, rules))
  end, 200)
  pending[buf] = timer
end

function M.teardown()
  enabled = false
  for buf in pairs(pending) do cancel(buf) end
  active = {}
  vim.diagnostic.reset(M.ns)
end

local function start()
  enabled = true
  for _, buf in ipairs(api.nvim_list_bufs()) do schedule(buf) end
end

function M.toggle()
  if enabled then M.teardown() else start() end
  vim.notify("nowsync lint: " .. (enabled and "ON" or "OFF"))
end

function M.setup(group, opts)
  M.teardown()
  rules = opts
  root = require("nowsync.config").options.root .. "/"
  api.nvim_create_autocmd({ "BufReadPost", "BufNewFile", "TextChanged", "TextChangedI", "TextChangedP" }, {
    group = group, pattern = "*.js", callback = function(ev) schedule(ev.buf) end,
  })
  api.nvim_create_autocmd({ "BufUnload", "BufWipeout", "BufFilePost" }, {
    group = group,
    callback = function(ev)
      cancel(ev.buf)
      if active[ev.buf] then vim.diagnostic.reset(M.ns, ev.buf) end
      active[ev.buf] = nil
      if ev.event == "BufFilePost" then schedule(ev.buf) end
    end,
  })
  if opts then start() end
end

return M
