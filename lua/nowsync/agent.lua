-- Text for AI agents that work in the workspace. Our own words; for commands they are sent to snu itself.
local util = require("nowsync.util")

local M = {}

local BEGIN, END = "<!-- nowsync:begin -->", "<!-- nowsync:end -->"
M.FILES = { "AGENTS.md", "CLAUDE.md", ".cursorrules", ".windsurfrules", ".clinerules", ".github/copilot-instructions.md" }

local function root() return require("nowsync.config").options.root end

function M.text()
  return table.concat({
    "ServiceNow workspace: " .. root(),
    "Files: <instance>/<scope>/<table>/<name>.<field>.<ext>; widgets, UI pages and headers/footers use a folder per record.",
    "<table>/_map.json maps names to sys_ids; do not edit it, and leave files starting with _ alone.",
    "Use the `snu` command line tool for the instance. Run `snu discover --json` first to see what is allowed.",
    "Always pass --instance <instance folder name>. MCP clients can be set up with `snu setup`.",
    "If a command answers E_REVIEW_PENDING, wait with `snu review result <id>`; never send it again or work around it.",
    "Files you change here appear in the user's Neovim queue; the user decides when they are pushed.",
  }, "\n")
end

function M.copy()
  vim.fn.setreg('"', M.text())
  pcall(vim.fn.setreg, "+", M.text())
  util.notify("Copied a short workspace description for AI agents.")
end

--- Put the text in a marked block of a file's content. nil when the markers are damaged.
function M.merge(old)
  local block = BEGIN .. "\n" .. M.text() .. "\n" .. END
  local b, e = old:find(BEGIN, 1, true), select(2, old:find(END, 1, true))
  if not b and not e then return (old == "" and "" or old:gsub("\n*$", "\n\n")) .. block .. "\n" end
  if not b or not e or e < b then return nil end
  return old:sub(1, b - 1) .. block .. old:sub(e + 1)
end

--- Update the block in the agent files that exist in the workspace. create = make AGENTS.md if there is none.
function M.install(create)
  local found, changed = false, {}
  for _, name in ipairs(M.FILES) do
    local file = root() .. "/" .. name
    local old = vim.fn.isdirectory(file) == 0 and util.read_file(file)
    if old then
      found = true
      local new = M.merge(old)
      if not new then
        util.warn(name .. " has only one of the nowsync markers; left alone.")
      elseif new ~= old and util.is_modified(file) then
        util.warn(name .. " has unsaved changes; left alone.")
      elseif new ~= old and util.write_file(file, new) then
        table.insert(changed, name)
        util.reload(file)
      end
    end
  end
  if not found and create then
    util.write_file(root() .. "/AGENTS.md", M.merge(""))
    table.insert(changed, "AGENTS.md")
  end
  if #changed > 0 then util.notify("Updated the nowsync block in " .. table.concat(changed, ", ")) end
  if #changed == 0 and create then util.notify("The agent files are up to date.") end
end

return M
