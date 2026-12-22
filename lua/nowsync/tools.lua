-- Smaller commands: code search, screenshot, preview, update set / application switch, agent text,
-- Jelly snippets and the info view.
local util = require("nowsync.util")
local path = require("nowsync.path")
local errors = require("nowsync.errors")
local guard = require("nowsync.guard")
local view = require("nowsync.view")
local instance = require("nowsync.instance")

local M = {}

local function cfg() return require("nowsync.config").options end

-- search (SN Utils Pro) ----------------------------------------------------------------------------

function M.search(term)
  if not term or term == "" then return util.warn("Usage: :NowSync search <text>") end
  if vim.startswith(term, "-") then return util.warn("The search text can't start with '-'.") end
  instance.require(function(inst)
    util.snu({ "search", term, "--limit", "50", "--instance", inst, "--json" }, {}, function(ok, data, res)
      if not ok then return errors.notify("Search", data, res) end
      local results = type(data) == "table" and data.results or {}
      view.open("search", {
        render = function(add)
          add(("'%s' on %s"):format(term, inst), nil, "Title")
          view.hint(add, "<CR> open")
          if #results == 0 then add("No matches.") end
          for _, t in ipairs(results) do
            add(("%s (%s)"):format(t.tableLabel or t.tableName, tostring(t.rowCount or #(t.hits or {}))), nil, "Directory")
            for _, h in ipairs(t.hits or {}) do
              for _, m in ipairs(h.matches or {}) do
                local shown = false
                for _, l in ipairs(m.lineMatches or {}) do
                  if l.isMatch then
                    shown = true
                    add(("  %s.%s:%s  %s"):format(h.name or h.sysId, m.field, tostring(l.lineNumber or "?"),
                      vim.trim(tostring(l.content or "")):sub(1, 160)),
                      { table = t.tableName, id = h.sysId, field = m.field, line = tonumber(l.lineNumber) })
                  end
                end
                if not shown then
                  add(("  %s.%s"):format(h.name or h.sysId, m.field), { table = t.tableName, id = h.sysId, field = m.field })
                end
              end
            end
          end
        end,
        keys = {
          ["<CR>"] = { function(it)
            if not it then return end
            require("nowsync.scope").open_field(inst, it.table, it.id, it.field, function()
              if it.line then pcall(vim.api.nvim_win_set_cursor, 0, { it.line, 0 }) end
            end)
          end, "open the record field" },
        },
      })
    end)
  end)
end

-- browser helpers ----------------------------------------------------------------------------------

function M.screenshot(url)
  local file = vim.api.nvim_buf_get_name(0)
  instance.require(function(inst)
    if not url or url == "" then
      local info = path.parse(file)
      local id = info and path.sys_id(info)
      if not id then return util.warn("Usage: :NowSync screenshot <url> (or run it in a synced file)") end
      url = instance.record_url(info, id)
    end
    -- without a URL snu would take any ServiceNow tab
    if not url:match("^https?://") then return util.warn("The address must start with http:// or https://") end
    util.notify("Taking a screenshot. The page must be open in the browser.")
    util.snu({ "screenshot", "--url", url, "--instance", inst, "--json" }, { cwd = cfg().root }, function(ok, data, res)
      if not ok then return errors.notify("Screenshot", data, res) end
      local shot = type(data) == "table" and data.filePath
      if type(shot) ~= "string" then return util.warn("snu returned no file.") end
      if not vim.startswith(shot, "/") and not shot:match("^%a:") then shot = util.in_root(shot) end
      util.notify("Screenshot: " .. tostring(shot))
      if shot and vim.uv.fs_stat(shot) then vim.ui.open(shot) end
    end)
  end)
end

--- Open a page from the widget's _test_urls.txt.
function M.preview()
  local file = vim.api.nvim_buf_get_name(0)
  local list = util.read_file(vim.fs.dirname(file) .. "/_test_urls.txt")
  local inst = path.context(file).instance
  local urls = {}
  for line in (list or ""):gmatch("[^\r\n]+") do
    line = vim.trim(line)
    if line:match("^/") and inst then line = instance.url(inst) .. line end
    if line:match("^https?://") then table.insert(urls, line) end
  end
  if #urls == 0 then return util.warn("No addresses in _test_urls.txt next to this file.") end
  if #urls == 1 then return vim.ui.open(urls[1]) end
  vim.ui.select(urls, { prompt = "Preview" }, function(u) if u then vim.ui.open(u) end end)
end

-- update set and application -----------------------------------------------------------------------

local KINDS = {
  updateset = { table = "sys_update_set", query = "state=in progress^ORDERBYname", label = "update set",
    fields = "sys_id,name,application.scope" },
  application = { table = "sys_scope", query = "ORDERBYname", label = "application", fields = "sys_id,name,scope" },
}
KINDS.app = KINDS.application

--- Change the update set or application of the browser session. Pushes follow this selection.
function M.switch(kind, filter)
  local k = KINDS[kind or ""]
  if not k then return util.warn("Usage: :NowSync switch updateset|application [name]") end
  if filter and filter:find("^", 1, true) then return util.warn("The name can't contain ^.") end
  instance.require(function(inst)
    local query = (filter and filter ~= "") and ("nameLIKE" .. filter .. "^" .. k.query) or k.query
    util.snu({ "query", k.table, query, "--fields", k.fields, "--limit", "500", "--no-links", "--instance", inst, "--json" }, {},
      function(ok, data, res)
        if not ok then return errors.notify("Listing " .. k.label .. "s", data, res) end
        local items = data and data.records or {}
        if #items == 0 then return util.warn("No matching " .. k.label .. " on " .. inst .. ".") end
        if data.more then util.warn("Only the first 500 are listed; add part of the name to narrow it down.") end
        vim.ui.select(items, {
          prompt = ("Switch %s on %s"):format(k.label, inst),
          format_item = function(r)
            local scope = r.scope or r["application.scope"]
            return r.name .. (scope and scope ~= "" and "  [" .. scope .. "]" or "")
          end,
        }, function(r)
          if not r or not path.valid_id(r.sys_id) then return end
          if not guard.confirm(inst, ("Switch the %s to %s"):format(k.label, r.name), { on = true }) then return end
          errors.run_reviewed("The switch", { "switch", k == KINDS.updateset and "updateset" or "application", r.sys_id,
            "--no-reload", "--instance", inst, "--json" }, {}, function(done, d2, r2)
            if not done then return errors.notify("Switch", d2, r2, { write = true }) end
            util.notify(("Now using %s '%s' on %s. Reload open browser pages to see it there."):format(k.label, r.name, inst))
          end)
        end)
      end)
  end)
end

-- agent text ---------------------------------------------------------------------------------------

function M.agent()
  local text = table.concat({
    "ServiceNow workspace: " .. cfg().root,
    "Files: <instance>/<scope>/<table>/<name>.<field>.<ext>; widgets, UI pages and headers/footers use a folder per record.",
    "<table>/_map.json maps names to sys_ids; do not edit it, and leave files starting with _ alone.",
    "Use the `snu` command line tool for the instance. Run `snu discover --json` first to see what is allowed.",
    "Always pass --instance <instance folder name>. MCP clients can be set up with `snu setup`.",
    "If a command answers E_REVIEW_PENDING, wait with `snu review result <id>`; never send it again or work around it.",
    "Files you change here appear in the user's Neovim queue; the user decides when they are pushed.",
  }, "\n")
  vim.fn.setreg('"', text)
  pcall(vim.fn.setreg, "+", text)
  util.notify("Copied a short workspace description for AI agents.")
end

-- Jelly snippets -----------------------------------------------------------------------------------

M.JELLY = {
  ["g:evaluate"] = '<g:evaluate var="jvar_${1:name}" object="${2:true}">\n\t$0\n</g:evaluate>',
  ["g:evaluate jelly"] = '<g:evaluate var="jvar_${1:name}" jelly="true">\n\tvar value = jelly.jvar_${2:input};\n\t$0\n</g:evaluate>',
  ["g:ui_form"] = "<g:ui_form>\n\t$0\n</g:ui_form>",
  ["g:ui_input_field"] = '<g:ui_input_field name="${1:name}" label="${2:Label}" value="$0"/>',
  ["g:ui_reference"] = '<g:ui_reference name="${1:name}" table="${2:sys_user}" query="${3:active=true}"/>',
  ["g:include_script"] = '<g:include_script src="${1:script}.jsdbx"/>',
  ["g:macro_invoke"] = '<g:macro_invoke macro="${1:macro}" $0/>',
  ["g:dialog_buttons_ok_cancel"] = '<g:dialog_buttons_ok_cancel ok="return ${1:onOk}();" cancel="return ${2:onCancel}();"/>',
  ["j:if"] = '<j:if test="\\${${1:jvar_condition}}">\n\t$0\n</j:if>',
  ["j:choose"] = '<j:choose>\n\t<j:when test="\\${${1:jvar_condition}}">\n\t\t$2\n\t</j:when>\n\t<j:otherwise>\n\t\t$0\n\t</j:otherwise>\n</j:choose>',
  ["j:forEach"] = '<j:forEach items="\\${${1:jvar_items}}" var="jvar_${2:item}">\n\t$0\n</j:forEach>',
  ["j:while"] = '<j:while test="\\${${1:gr}.next()}">\n\t$0\n</j:while>',
  ["j:set"] = '<j:set var="jvar_${1:name}" value="$0"/>',
  ["j:set_if"] = '<j:set_if var="jvar_${1:name}" test="\\${${2:condition}}" true="$3" false="$0"/>',
}

function M.snippet(name)
  local function insert(n)
    if n and M.JELLY[n] then
      vim.snippet.expand(M.JELLY[n])
    elseif n then
      util.warn("No snippet named " .. n)
    end
  end
  if name and name ~= "" then return insert(name) end
  local all = vim.tbl_keys(M.JELLY)
  table.sort(all)
  vim.ui.select(all, { prompt = "Jelly snippet" }, insert)
end

-- info ---------------------------------------------------------------------------------------------

function M.info()
  local file = vim.api.nvim_buf_get_name(0)
  local info, why = path.parse(file)
  local ctx = path.context(file)
  view.open("info", {
    render = function(add)
      local st, o = require("nowsync.status").state(), cfg()
      add("nowsync.nvim", nil, "Title")
      view.hint(add, "<CR> run")
      add("Workspace   " .. o.root)
      add("Bridge      " .. (st.bridge == nil and "not checked" or st.bridge and "running" or "stopped")
        .. (st.connected == false and ", no helper tab" or st.connected and ", connected" or ""))
      add("Watching    " .. (o.monitor_external and require("nowsync.monitor").watching() .. " folders" or "off"))
      local instances = instance.list()
      for i, n in ipairs(instances) do
        add((i == 1 and "Instances   " or "            ") .. n .. (path.is_safe_instance(n) and "" or "   asks before writing"))
      end
      add("")
      add("Current file", nil, "Directory")
      if info then
        local id = path.sys_id(info)
        local q = require("nowsync.queue").get(file)
        add("Record      " .. path.label(info))
        add("Scope       " .. info.scope .. " on " .. info.instance)
        add("sys_id      " .. (id or "none: :NowSync create makes the record"))
        add("Queue       " .. (q and q.state .. (q.reason and ": " .. q.reason or "") or "in sync, as far as this session knows"))
        if id then add("Address     " .. instance.record_url(info, id), { url = instance.record_url(info, id) }, "Underlined") end
      else
        add(why or (ctx.instance and "Not a synced field." or "Outside the workspace."))
      end
      add("")
      add("Actions", nil, "Directory")
      for _, a in ipairs({ { "queue", "Pending Saves" }, { "tree", "Scope tree" }, { "scope", "Load the scope" },
        { "status", "Connection and permissions (reads from the instance)" }, { "metadata", "Load names for completion" } }) do
        add(("  :NowSync %-10s %s"):format(a[1], a[2]), { cmd = a[1] })
      end
      for _, l in ipairs({ { "SN Utils", "https://snutils.com" }, { "snu CLI", "https://www.npmjs.com/package/@snutils/snu" } }) do
        add(("  %-19s %s"):format(l[1], l[2]), { url = l[2] }, "Underlined")
      end
      add("")
      add("Settings (change them in setup())", nil, "Directory")
      local keys = vim.tbl_keys(o)
      table.sort(keys)
      for _, k in ipairs(keys) do add(("  %-24s %s"):format(k, vim.inspect(o[k]):gsub("%s+", " "))) end
    end,
    keys = {
      ["<CR>"] = { function(it)
        if not it then return end
        if it.url then return vim.ui.open(it.url) end
        vim.cmd("close")
        vim.cmd("NowSync " .. it.cmd)
      end, "run the action / open the link" },
    },
  })
end

return M
