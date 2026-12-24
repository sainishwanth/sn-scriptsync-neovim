local M = {}

function M.notify(msg, level)
  vim.schedule(function()
    vim.notify(msg, level or vim.log.levels.INFO, { title = "nowsync" })
  end)
end

function M.warn(msg) M.notify(msg, vim.log.levels.WARN) end
function M.error(msg) M.notify(msg, vim.log.levels.ERROR) end

function M.is_windows()
  return vim.fn.has("win32") == 1
end

--- Optional debug log (config.log_level). Command lines and outcomes only, never file content.
function M.log(msg)
  if not require("nowsync.config").options.log_level then return end
  local fd = io.open(vim.fs.joinpath(vim.fn.stdpath("log"), "nowsync.log"), "a")
  if not fd then return end
  fd:write(os.date("%Y-%m-%dT%H:%M:%S ") .. msg .. "\n")
  fd:close()
end

--- Resolve a global npm shim to Node and its script, so no argument passes through cmd.exe.
function M.npm_cmd(name)
  if not M.is_windows() then return { name } end
  local shim = vim.fn.exepath(name)
  if shim:lower():match("%.exe$") then return { shim } end
  local node = vim.fn.exepath("node.exe")
  local err = "Cannot resolve " .. name .. " to Node.js. Check the npm installation or set snu_cmd to a Node command."
  if shim == "" or node == "" then return nil, err end
  local dir = vim.fs.dirname(vim.fs.normalize((shim:gsub("\\", "/"))))
  local pkg = dir .. "/node_modules" .. (name == "snu" and "/@snutils/snu" or "/npm")
  local manifest = M.read_json(pkg .. "/package.json")
  local bin = manifest and manifest.bin
  if type(bin) == "table" then bin = bin[name] end
  if type(bin) == "string" and bin:lower():match("%.[cm]?js$") then
    local entry = vim.fs.normalize(pkg .. "/" .. bin)
    if vim.startswith(entry, pkg .. "/") and vim.fn.filereadable(entry) == 1 then return { node, entry } end
  end
  return nil, err
end

--- Command prefix for the SN Utils CLI, or nil and a reason.
function M.snu_cmd()
  local cfg = require("nowsync.config").options
  if cfg.snu_cmd then
    return type(cfg.snu_cmd) == "table" and vim.deepcopy(cfg.snu_cmd) or { cfg.snu_cmd }
  end
  if vim.fn.executable("snu") == 1 then return M.npm_cmd("snu") end
  if not M.is_windows() then return { "npx", "-y", "@snutils/snu@latest" } end
  -- npx starts snu through a shell on Windows, which would change query arguments.
  return nil, "snu not found. Run `npm install -g @snutils/snu`, then restart Neovim, or set snu_cmd."
end

--- Decode JSON that may be preceded by plain diagnostic lines. null becomes nil.
function M.decode(s)
  if type(s) ~= "string" then return nil end
  local opts = { luanil = { object = true, array = true } }
  local at = 1
  while at do
    local ok, val = pcall(vim.json.decode, s:sub(at), opts)
    if ok and type(val) == "table" then return val end
    local nl = s:find("\n[%s]*[{%[]", at)
    at = nl and nl + 1
  end
  return nil
end

--- Run snu with args. cb(ok, decoded_json_or_nil, result) is called on the main loop.
--- opts: { cwd, stdin = string, background = no reconnect picker }
function M.snu(args, opts, cb)
  opts = opts or {}
  local cmd, reason = M.snu_cmd()
  if not cmd then
    return vim.schedule(function() cb(false, nil, { code = -1, stdout = "", stderr = reason }) end)
  end
  vim.list_extend(cmd, args)
  local ok_spawn, err = pcall(vim.system, cmd, { text = true, cwd = opts.cwd, stdin = opts.stdin }, function(res)
    local ok = res.code == 0
    local data = M.decode(ok and res.stdout or res.stderr)
    vim.schedule(function()
      M.log(("snu %s -> %d %s"):format(table.concat(args, " ", 1, math.min(2, #args)), res.code,
        type(data) == "table" and data.code or ""))
      require("nowsync.status").observe(args, ok, data, opts.background)
      cb(ok, data, res)
    end)
  end)
  if not ok_spawn then
    vim.schedule(function()
      cb(false, nil, { code = -1, stdout = "", stderr = tostring(err) })
    end)
  end
end

function M.read_file(path)
  local fd = io.open(path, "rb")
  if not fd then return nil end
  local data = fd:read("*a")
  fd:close()
  return data
end

--- Write bytes. atomic = write a sibling temp file and rename it into place.
function M.write_file(path, data, atomic)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local target = atomic and (path .. ".nowsync-" .. vim.uv.os_getpid()) or path
  local fd, err = io.open(target, "wb")
  if not fd then return false, err end
  local wrote, werr = fd:write(data)
  local closed, cerr = fd:close() -- a full disk can show up only here
  if not wrote or not closed then
    if atomic then os.remove(target) end
    return false, werr or cerr
  end
  if atomic then
    local ok, rerr = vim.uv.fs_rename(target, path)
    if not ok then
      os.remove(target)
      return false, rerr
    end
  end
  return true
end

function M.read_json(path)
  return M.decode(M.read_file(path))
end

--- Pretty-printed one-level JSON object, keys sorted (for _map.json and small state files).
function M.encode_map(t)
  local keys = vim.tbl_keys(t)
  if #keys == 0 then return "{}\n" end
  table.sort(keys)
  local lines = {}
  for _, k in ipairs(keys) do
    table.insert(lines, ("  %s: %s"):format(vim.json.encode(k), vim.json.encode(t[k])))
  end
  return "{\n" .. table.concat(lines, ",\n") .. "\n}\n"
end

--- Indented JSON, keys sorted.
function M.pretty(v, indent)
  indent = indent or ""
  if type(v) ~= "table" then return vim.json.encode(v) end
  local inner, out = indent .. "  ", {}
  local list = vim.islist(v) and (#v > 0 or getmetatable(v) == nil)
  if not next(v) then return list and "[]" or "{}" end
  if list then
    for _, x in ipairs(v) do table.insert(out, inner .. M.pretty(x, inner)) end
  else
    local keys = vim.tbl_keys(v)
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, k in ipairs(keys) do
      table.insert(out, ("%s%s: %s"):format(inner, vim.json.encode(tostring(k)), M.pretty(v[k], inner)))
    end
  end
  return (list and "[\n" or "{\n") .. table.concat(out, ",\n") .. "\n" .. indent .. (list and "]" or "}")
end

function M.hash(s)
  local ok, h = pcall(vim.fn.sha256, s)
  return ok and h or s
end

--- Keep the configured root spelling for queue keys, without changing record names.
function M.normalize(file, root)
  if not M.is_windows() then return vim.fs.normalize(file) end
  file = vim.fs.normalize((file:gsub("\\", "/")))
  root = root or require("nowsync.config").options.root
  local prefix = root:gsub("/$", "") .. "/"
  if file:sub(1, #prefix):lower() == prefix:lower() then return prefix .. file:sub(#prefix + 1) end
  return file
end

--- One spelling per file or folder, for comparing and as a key. Not for display or commands.
function M.path_key(p)
  if M.is_windows() then p = p:gsub("\\", "/"):lower() end
  return vim.fs.normalize(p)
end

--- Whether `file` is `dir` or below it.
function M.is_within(file, dir)
  return vim.startswith(M.path_key(file) .. "/", M.path_key(dir):gsub("/$", "") .. "/")
end

local function windows_name(s)
  if s:find('[<>?"|*%c]') or s:find("[. ]$") then return false end
  local base = s:match("^[^.]*"):gsub(" +$", ""):upper()
  base = base:gsub("¹", "1"):gsub("²", "2"):gsub("³", "3")
  return base ~= "CON" and base ~= "PRN" and base ~= "AUX" and base ~= "NUL"
    and base ~= "CONIN$" and base ~= "CONOUT$" and not base:match("^COM[1-9]$") and not base:match("^LPT[1-9]$")
end

--- A single safe path segment (used for every name that comes from outside).
function M.is_segment(s)
  return type(s) == "string" and s ~= "" and s ~= "." and s ~= ".." and not s:find("[/\\%z:]")
    and s:sub(1, 1) ~= "~" and (not M.is_windows() or windows_name(s))
end

--- Resolve a workspace-relative path from snu output. nil when it escapes the workspace.
function M.in_root(rel)
  if type(rel) ~= "string" or rel == "" then return nil end
  for _, seg in ipairs(vim.split(rel:gsub("\\", "/"), "/")) do
    if not M.is_segment(seg) then return nil end
  end
  local root = require("nowsync.config").options.root
  local file = root:gsub("/$", "") .. "/" .. rel:gsub("\\", "/")
  local real, real_root = vim.uv.fs_realpath(file), vim.uv.fs_realpath(root)
  if real and real_root then
    local prefix = vim.fs.normalize(real_root):gsub("/$", "") .. "/"
    if not vim.startswith(M.normalize(real, prefix), prefix) then return nil end
  end
  return file
end

--- Make a value safe to use as a file name (same visible result as snu's own naming).
function M.file_name(name)
  local file = (name:gsub("[^%w%._%-%+]", ""):gsub("%.", "-"))
  return M.is_windows() and not windows_name(file) and "" or file
end

--- The loaded buffer showing `file`, or nil. (bufnr() would treat the path as a pattern.)
function M.buf_for(file)
  file = M.normalize(file)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and M.normalize(vim.api.nvim_buf_get_name(b)) == file then return b end
  end
end

function M.is_modified(file)
  local b = M.buf_for(file)
  return b ~= nil and vim.bo[b].modified
end

--- Re-read a file that changed on disk into its buffer. force also discards unsaved edits.
function M.reload(file, force)
  local b = M.buf_for(file)
  if not b then return end
  if force and vim.bo[b].modified then
    vim.api.nvim_buf_call(b, function() vim.cmd("silent edit!") end)
  else
    pcall(vim.cmd.checktime, b)
  end
end

function M.edit(file) vim.cmd.edit(vim.fn.fnameescape(file)) end

function M.plural(n, word) return ("%d %s%s"):format(n, word, n == 1 and "" or "s") end

return M
