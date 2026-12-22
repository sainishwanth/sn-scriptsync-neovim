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

return M
