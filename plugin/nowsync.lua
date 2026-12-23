if vim.g.loaded_nowsync then return end
vim.g.loaded_nowsync = true

vim.api.nvim_create_user_command("NowSync", function(opts)
  require("nowsync").command(opts)
end, {
  nargs = "*",
  range = true,
  complete = function(arglead, cmdline) return require("nowsync").complete(arglead, cmdline) end,
  desc = "ServiceNow ScriptSync (SN Utils) for Neovim",
})

-- No default keys; map these, e.g. vim.keymap.set("n", "<leader>nq", "<Plug>(nowsync-queue)")
for _, name in ipairs({ "push", "queue", "sync", "refresh", "browser", "compare", "history", "tree", "files", "scope",
  "metadata", "run", "bg", "info", "preview", "form", "grab" }) do
  vim.keymap.set("n", ("<Plug>(nowsync-%s)"):format(name), ("<Cmd>NowSync %s<CR>"):format(name))
end
vim.keymap.set("n", "<Plug>(nowsync-scope-all)", "<Cmd>NowSync scope!<CR>")
vim.keymap.set("n", "<Plug>(nowsync-sdk-deploy)", "<Cmd>NowSync sdk deploy<CR>")
vim.keymap.set("x", "<Plug>(nowsync-bg)", ":NowSync bg<CR>")
vim.keymap.set("x", "<Plug>(nowsync-run)", ":NowSync run<CR>")
