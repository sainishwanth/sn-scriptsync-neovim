-- Diff a workspace file against text from the instance. The left side is a read-only scratch buffer.
local M = {}

local seq = 0

--- opts: { tab = false to reuse the current tab, url = source record in the browser }
function M.open(file, text, label, opts)
  opts = opts or {}
  if opts.tab ~= false then vim.cmd.tabnew() end
  if opts.buf then vim.api.nvim_win_set_buf(0, opts.buf) else require("nowsync.util").edit(file) end
  local target = vim.api.nvim_get_current_buf()
  local ft = vim.bo[target].filetype
  vim.cmd("leftabove vsplit")
  local buf = vim.api.nvim_create_buf(false, true)
  seq = seq + 1
  vim.api.nvim_buf_set_name(buf, ("nowsync://%d/%s/%s"):format(seq, label:gsub("[/\\]", "-"), vim.fs.basename(file)))
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split((text:gsub("\r\n", "\n"):gsub("\n$", "")), "\n"))
  vim.api.nvim_win_set_buf(0, buf)
  vim.bo[buf].bufhidden, vim.bo[buf].modifiable, vim.bo[buf].filetype = "wipe", false, ft
  vim.b[buf].nowsync_source_url = opts.url
  vim.cmd("diffthis")
  vim.cmd("wincmd p")
  vim.cmd("diffthis")
  return buf
end

--- Diff two texts that have no workspace file.
function M.texts(a, b, label_a, label_b, ft)
  vim.cmd.tabnew()
  for i, side in ipairs({ { a, label_a }, { b, label_b } }) do
    if i == 2 then vim.cmd("rightbelow vsplit") end
    local buf = vim.api.nvim_create_buf(false, true)
    seq = seq + 1
    vim.api.nvim_buf_set_name(buf, ("nowsync://%d/%s"):format(seq, side[2]:gsub("[/\\]", "-")))
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split((side[1]:gsub("\r\n", "\n"):gsub("\n$", "")), "\n"))
    vim.api.nvim_win_set_buf(0, buf)
    vim.bo[buf].bufhidden, vim.bo[buf].modifiable, vim.bo[buf].filetype = "wipe", false, ft or "javascript"
    vim.cmd("diffthis")
  end
end

return M
