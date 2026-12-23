-- JSON buffers for values that don't fit on a command line. Editing sends nothing; :w submits, and the
-- caller still asks through guard.lua.
local util = require("nowsync.util")

local M = {}

local ns = vim.api.nvim_create_namespace("nowsync-form")
local seq = 0

--- opts: { title, body = table, hint = string,
---         submit = function(data, done) } ; done(true) closes the buffer, done(false) keeps it for editing
function M.open(opts)
  seq = seq + 1
  vim.cmd("botright 14split")
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, ("nowsync://form/%d/%s.json"):format(seq, opts.title:gsub("[^%w_%-]+", "-")))
  vim.api.nvim_win_set_buf(0, buf)
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].filetype = "acwrite", "hide", "json"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(util.pretty(opts.body), "\n"))
  vim.bo[buf].modified = false
  vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, {
    virt_text = { { "  " .. opts.title .. ": " .. (opts.hint or ":w sends it, :q! drops it"), "Comment" } },
  })
  local busy, attempt = false, {}
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    buffer = buf,
    callback = function()
      if busy then return util.warn("Still waiting for the answer to the last :w.") end
      local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
      local ok, data = pcall(vim.json.decode, text)
      if not ok or type(data) ~= "table" then return util.error("Not valid JSON; nothing was sent.") end
      busy = true
      vim.bo[buf].modifiable = false -- the answer may close the buffer or replace its text
      opts.submit(data, function(sent, rest)
        busy = false
        if not vim.api.nvim_buf_is_valid(buf) then return end
        vim.bo[buf].modifiable = true
        if sent then return vim.api.nvim_buf_delete(buf, { force = true }) end
        if rest then vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(util.pretty(rest), "\n")) end
      end, attempt)
    end,
  })
  return buf
end

return M
