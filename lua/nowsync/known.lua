-- Content hashes nowsync has already accounted for (pulled, pushed or saved here).
-- The file monitor ignores a change whose content is already known.
local util = require("nowsync.util")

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

--- Same, for content that is on the instance: pulled, pushed and confirmed, or sent from the browser.
function M.synced(file, hash) instance[vim.fs.normalize(file)] = M.mark(file, hash) end

--- True when `text` is what this session last saw on the instance for the file.
function M.is_synced(file, text)
  local hash = instance[vim.fs.normalize(file)]
  return hash ~= nil and text ~= nil and util.hash(text) == hash
end

return M
