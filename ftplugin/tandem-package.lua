-- Buffer settings for package.tdm, the package manifest.
--
-- The manifest is `name = "..."` lines and `#` comments: it is not Tandem
-- source, so nothing here starts the parser, the language server, the
-- formatter or the text objects.

vim.bo.commentstring = '# %s'
vim.bo.comments = ':#'
vim.bo.textwidth = 100

vim.opt_local.expandtab = true
vim.opt_local.shiftwidth = 2
vim.opt_local.softtabstop = 2
vim.opt_local.tabstop = 2

local undo = 'setlocal commentstring< comments< textwidth< expandtab< shiftwidth< softtabstop< tabstop<'
vim.b.undo_ftplugin = (vim.b.undo_ftplugin and (vim.b.undo_ftplugin .. ' | ') or '') .. undo
