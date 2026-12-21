if vim.g.loaded_nowsync then return end
vim.g.loaded_nowsync = true

vim.api.nvim_create_user_command("NowSync", function(opts)
  require("nowsync").command(opts)
end, {
  nargs = "*",
  complete = function(arglead, cmdline) return require("nowsync").complete(arglead, cmdline) end,
  desc = "ServiceNow ScriptSync (SN Utils) for Neovim",
})
