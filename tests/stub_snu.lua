-- Stand-in for the snu CLI: `nvim -l tests/stub_snu.lua <args>`. Never talks to anything.
-- $NOWSYNC_STUB_DIR/rules.json : [{ match, code?, out?, err?, delay?, once?, write? }], first match wins
-- $NOWSYNC_STUB_DIR/calls/*.json  : one file per call { args, stdin, t0, t1 }, named by time
local dir = assert(os.getenv("NOWSYNC_STUB_DIR"), "NOWSYNC_STUB_DIR not set")
local args = {}
for i = 1, #arg do args[i] = arg[i] end
local line = table.concat(args, " ")
local t0 = vim.uv.hrtime()

local function has(flag) return vim.tbl_contains(args, flag) end

local stdin
if (line:match("^record update") or line:match("^record create%-many") or line:match("^run")) and not has("--file") then
  -- Read the pipe as bytes, bypassing Windows text-mode CRLF conversion.
  local chunks = {}
  while true do
    local chunk, err = vim.uv.fs_read(0, 65536, -1)
    if not chunk or chunk == "" then
      assert(not err or err:match("^EPIPE"), err)
      break
    end
    table.insert(chunks, chunk)
  end
  stdin = table.concat(chunks)
end

local function slurp(p)
  local fd = io.open(p, "rb")
  if not fd then return nil end
  local s = fd:read("*a")
  fd:close()
  return s
end

local rule
for i, r in ipairs(vim.json.decode(slurp(dir .. "/rules.json") or "[]")) do
  local used = dir .. "/used_" .. (r.id or i)
  if line:find(r.match, 1, true) and not (r.once and vim.uv.fs_stat(used)) then
    if r.once then assert(io.open(used, "w")):close() end
    rule = r
    break
  end
end
rule = rule or {}
if rule.delay then vim.uv.sleep(rule.delay) end
for p, content in pairs(rule.write or {}) do
  vim.fn.mkdir(vim.fs.dirname(p), "p")
  local fd = assert(io.open(p, "wb"))
  fd:write(content)
  fd:close()
end

local out = rule.out
if not out and not rule.err then
  if line:match("^record update%-batch") then
    out = { success = true, persisted = vim.json.decode(stdin), warnings = {} }
  elseif line:match("^record update ") then
    out = { success = true, verified = true, field = args[5], persisted = { [args[5]] = stdin } }
  else
    out = vim.empty_dict()
  end
end

-- One file per call, renamed into place: appends from parallel processes can overwrite each other on Windows.
local t1 = vim.uv.hrtime()
local call = ("%s/calls/%020d-%d.json"):format(dir, t1, vim.uv.os_getpid())
vim.fn.mkdir(dir .. "/calls", "p")
local fd = assert(io.open(call .. ".part", "wb"))
fd:write(vim.json.encode({ args = args, stdin = stdin, t0 = t0, t1 = t1 }))
fd:close()
assert(vim.uv.fs_rename(call .. ".part", call))

if rule.err then
  io.stderr:write(type(rule.err) == "string" and rule.err or vim.json.encode(rule.err))
  os.exit(rule.code or 1)
end
io.stdout:write(type(out) == "string" and out or vim.json.encode(out))
os.exit(rule.code or 0)
