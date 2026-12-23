-- Content hashes nowsync has already accounted for (pulled, pushed or saved here).
-- The file monitor ignores a change whose content is already known.
local util = require("nowsync.util")
local path = require("nowsync.path")

local M = {}

local hashes = {}

function M.get(file) return hashes[vim.fs.normalize(file)] end

--- Remember the current disk content (or the given hash) as accounted for.
function M.mark(file, hash)
  file = vim.fs.normalize(file)
  if not hash then
    local data = util.read_file(file)
    hash = data and util.hash(data)
  end
  hashes[file] = hash
  return hash
end

local instance = {} -- file -> hash of the content last seen on the instance

local versions = {}

function M.version(text)
  return vim.fn.sha256((text:gsub("\r\n", "\n"):gsub("\n$", "")))
end

-- One atomic file per workspace file and target. A remap must not inherit another record's version.
local function state(file, id)
  local key = vim.fn.sha256(vim.json.encode({ vim.fs.normalize(file), id }))
  return vim.fs.joinpath(vim.fn.stdpath("state"), "nowsync", "known", key)
end

function M.previous(file, id)
  local name = state(file, id)
  if versions[name] == nil then
    local hash = util.read_file(name)
    versions[name] = hash and #hash == 64 and hash:match("^%x+$") or false
  end
  return versions[name] or nil
end

local function target(file)
  local info = path.parse(file)
  return info and path.sys_id(info)
end

-- Pin the baseline before another editor can push a newer version of an open file.
function M.opened(file)
  local id = target(file)
  if id then M.previous(file, id) end
end

--- Keep exact session hashes for refresh and the monitor, comparison hashes for pushes.
function M.synced(file, hash, text, id)
  file = vim.fs.normalize(file)
  text = text or util.read_file(file)
  local actual = text and util.hash(text)
  instance[file] = M.mark(file, hash or actual)
  if not text or (hash and actual ~= hash) then return end
  id = id or target(file)
  if not id then return end
  local name = state(file, id)
  versions[name] = M.version(text)
  local ok, saved = pcall(util.write_file, name, versions[name], true)
  if not ok or not saved then util.warn("Could not save the instance version for " .. file) end
end

--- True when `text` is what this session last saw on the instance for the file.
function M.is_synced(file, text)
  local hash = instance[vim.fs.normalize(file)]
  return hash ~= nil and text ~= nil and util.hash(text) == hash
end

return M
