-- Right-click menu entries for synced buffers (option context_menu).
local M = {}

local ENTRIES = {
  { "Push", "push" }, { "Refresh from instance", "refresh" }, { "Compare with instance", "diff" },
  { "Open in instance", "browser" }, { "Record history", "history" }, { "Preview", "preview" },
  { "Load scope", "scope" }, { "Load scope with empty fields", "scope!" }, { "Load names for completion", "metadata" },
  { "New background script", "bg" }, { "New background script (scope)", "bg!" }, { "Run background script", "run" },
}
local SDK = { { "Deploy", "sdk deploy" }, { "Pull", "sdk pull" }, { "Preview a pull", "sdk preview" },
  { "Open record", "sdk open" }, { "Compare record", "sdk compare" }, { "Change instance", "sdk instance" } }

local function clear() pcall(vim.cmd, "silent! aunmenu PopUp.NowSync") end

--- Fill the menu for the buffer it is opened in; other buffers get none.
function M.update()
  clear()
  local path = require("nowsync.path")
  local file = vim.api.nvim_buf_get_name(0)
  local bg = path.background(file)
  local entries
  if path.sdk_project(file) and file ~= "" then
    entries = SDK
  elseif bg or path.parse(file) then
    entries = ENTRIES
  else
    return
  end
  for _, e in ipairs(entries) do
    local only_bg = e[2] == "run"
    if entries == SDK or (only_bg and bg) or (not only_bg and (not bg or e[2]:match("^bg") or e[2]:match("^scope") or e[2] == "metadata")) then
      local name = "PopUp.NowSync." .. e[1]:gsub("[ .]", "\\%0")
      vim.cmd(("nnoremenu <silent> %s <Cmd>NowSync %s<CR>"):format(name, e[2]))
      if e[2]:match("^bg") then vim.cmd(("xnoremenu <silent> %s :NowSync %s<CR>"):format(name, e[2])) end
    end
  end
end

function M.setup(group)
  vim.api.nvim_create_autocmd("MenuPopup", { group = group, callback = M.update })
end

M.clear = clear

--- Every command the menu can run.
function M.commands()
  return vim.tbl_map(function(e) return e[2] end, vim.list_extend(vim.list_slice(ENTRIES), SDK))
end

return M
