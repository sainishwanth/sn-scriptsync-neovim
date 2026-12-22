-- Scratch list buffers shared by the queue, scope, history and update set views.
local M = {}

local ns = vim.api.nvim_create_namespace("nowsync")
local views = {} -- name -> { buf, render, items }

local function draw(v)
  if not vim.api.nvim_buf_is_valid(v.buf) then return end
  local lines, items, marks = {}, {}, {}
  -- render(add): add(text, item, highlight)
  v.render(function(text, item, hl)
    for _, l in ipairs(vim.split(text, "\n")) do
      table.insert(lines, l)
      items[#lines] = item
      if hl then table.insert(marks, { #lines - 1, hl }) end
    end
  end)
  v.items = items
  vim.bo[v.buf].modifiable = true
  vim.api.nvim_buf_set_lines(v.buf, 0, -1, false, lines)
  vim.bo[v.buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(v.buf, ns, 0, -1)
  for _, m in ipairs(marks) do
    vim.api.nvim_buf_set_extmark(v.buf, ns, m[1], 0, { line_hl_group = m[2] })
  end
end

--- Open (or reuse) a view.
--- opts: { render = function(add), keys = { lhs = { fn(item), desc } }, side = true for a left column,
---         event = "User pattern" that redraws it }
function M.open(name, opts)
  local v = views[name]
  if v and vim.api.nvim_buf_is_valid(v.buf) then
    v.render, v.keys = opts.render, opts.keys
    local win = vim.fn.bufwinid(v.buf)
    if win ~= -1 then vim.api.nvim_set_current_win(win) else M.window(v.buf, opts.side) end
  else
    v = { buf = vim.api.nvim_create_buf(false, true), render = opts.render, keys = opts.keys }
    views[name] = v
    vim.api.nvim_buf_set_name(v.buf, "nowsync://" .. name)
    vim.bo[v.buf].bufhidden = "wipe"
    vim.bo[v.buf].filetype = "nowsync"
    M.window(v.buf, opts.side)
  end
  local keys = vim.tbl_extend("keep", opts.keys or {}, {
    q = { function() vim.cmd("silent! close") end, "close" },
    ["g?"] = { function() M.help(v) end, "show keys" },
  })
  v.keys = keys
  for lhs, k in pairs(keys) do
    vim.keymap.set("n", lhs, function()
      k[1](v.items[vim.api.nvim_win_get_cursor(0)[1]])
    end, { buffer = v.buf, nowait = true, desc = k[2] })
  end
  if opts.event then
    vim.api.nvim_create_autocmd("User", {
      group = vim.api.nvim_create_augroup("nowsync-view-" .. name, { clear = true }),
      pattern = opts.event,
      callback = function()
        if not vim.api.nvim_buf_is_valid(v.buf) then return true end
        draw(v)
      end,
    })
  end
  draw(v)
  return v.buf
end

function M.window(buf, side)
  if side then
    vim.cmd("topleft 40vsplit")
  else
    vim.cmd("botright 14split")
  end
  vim.api.nvim_win_set_buf(0, buf)
  local wo = vim.wo[vim.api.nvim_get_current_win()][0]
  wo.number, wo.relativenumber, wo.wrap, wo.cursorline, wo.signcolumn = false, false, false, true, "no"
  if side then wo.winfixwidth = true end
end

function M.refresh(name)
  if views[name] then draw(views[name]) end
end

function M.help(v)
  local lines = {}
  for lhs, k in pairs(v.keys) do table.insert(lines, ("%-6s %s"):format(lhs, k[2])) end
  table.sort(lines)
  vim.notify(table.concat(lines, "\n"))
end

--- One-line key summary for the top of a view.
function M.hint(add, text) add(text .. "  (g? keys, q close)", nil, "Comment") end

--- Open a file in a normal window instead of the view's own window.
function M.edit(file)
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.bo[vim.api.nvim_win_get_buf(w)].buftype == "" and vim.api.nvim_win_get_config(w).relative == "" then
      vim.api.nvim_set_current_win(w)
      return require("nowsync.util").edit(file)
    end
  end
  vim.cmd("rightbelow vsplit")
  require("nowsync.util").edit(file)
end

--- Show plain text in a scratch split.
function M.text(name, text, ft)
  local buf = M.open(name, { render = function(add) add(text) end })
  if ft then vim.bo[buf].filetype = ft end
  return buf
end

return M
