-- ServiceNow addresses for the instances in the workspace.
-- <root>/<instance>/_settings.json holds { name, url }. VS Code also stores a session token (g_ck) there;
-- nowsync reads only the url and never writes a token.
local util = require("nowsync.util")
local path = require("nowsync.path")

local M = {}

local urls = {} -- learned from `snu context`

local function cfg() return require("nowsync.config").options end

local function clean_url(url)
  if type(url) ~= "string" then return nil end
  local origin = url:match("^(https?://[%w%.%-]+:?%d*)")
  return origin
end

--- Base URL without a trailing slash.
function M.url(name)
  local settings = util.read_json(cfg().root .. "/" .. name .. "/_settings.json")
  return clean_url(settings and settings.url) or urls[name] or ("https://%s.service-now.com"):format(name)
end

--- Remember instance URLs from a `snu context` result. Creates _settings.json only where there is none.
function M.remember(ctx)
  for _, i in ipairs(type(ctx) == "table" and ctx.instances or {}) do
    local url = clean_url(i.url)
    if url and util.is_segment(i.name) then
      urls[i.name] = url
      local dir = cfg().root .. "/" .. i.name
      local file = dir .. "/_settings.json"
      if vim.uv.fs_stat(dir) and not vim.uv.fs_stat(file) and not vim.uv.fs_stat(dir .. "/settings.json") then
        util.write_file(file, util.encode_map({ name = i.name, url = url }))
      end
    end
  end
end

function M.record_url(info, sys_id)
  if info.table == "sp_widget" then
    return ("%s/sp_config?id=widget_editor&sys_id=%s"):format(M.url(info.instance), sys_id)
  end
  return ("%s/%s.do?sys_id=%s"):format(M.url(info.instance), info.table, sys_id)
end

--- Instance folders in the workspace.
function M.list()
  local out = {}
  for name, kind in vim.fs.dir(cfg().root) do
    local dir = cfg().root .. "/" .. name
    if kind == "directory" and not name:match("^[._]") and not path.NOT_INSTANCES[name]
      and not vim.uv.fs_stat(dir .. "/now.config.json") then
      table.insert(out, name)
    end
  end
  table.sort(out)
  return out
end

--- Include instances seen in context even before the first pull.
function M.known()
  local names = M.list()
  for name in pairs(urls) do
    if not vim.tbl_contains(names, name) then table.insert(names, name) end
  end
  return names
end

--- Instance of the current buffer, or nil.
function M.current()
  return path.context(vim.api.nvim_buf_get_name(0)).instance
end

--- cb(name|nil): current buffer's instance, the only one, or a picker.
function M.resolve(cb, prompt)
  local cur = M.current() or vim.b.nowsync_instance
  if cur then return cb(cur) end
  local all = M.list()
  if #all == 0 then return cb(nil) end
  if #all == 1 then return cb(all[1]) end
  vim.ui.select(all, { prompt = prompt or "ServiceNow instance" }, function(choice)
    if choice then cb(choice) end
  end)
end

--- Like resolve, but tells the user when there is no instance at all.
function M.require(cb, prompt)
  M.resolve(function(name)
    if not name then
      return util.warn("No instance folder in " .. cfg().root .. " yet. Send a script from the browser or pull one first.")
    end
    cb(name)
  end, prompt)
end

return M
