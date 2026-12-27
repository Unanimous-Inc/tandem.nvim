-- Minimal init for the headless test suite.
--
-- Puts only this plugin and Neovim's own runtime on 'runtimepath', so a test
-- never sees the user's config, the installed copy in site/, or a plugin
-- manager. Run through scripts/test.fish.

local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':h:h')
local runtime = vim.env.VIMRUNTIME or '/usr/share/nvim/runtime'

vim.opt.runtimepath = root .. ',' .. runtime .. ',' .. runtime .. '/after'
vim.opt.packpath = runtime
vim.cmd('filetype plugin indent on')

vim.opt.swapfile = false
vim.opt.backup = false
vim.opt.writebackup = false
vim.opt.shadafile = 'NONE'
vim.opt.undofile = false

package.path = root .. '/?.lua;' .. root .. '/?/init.lua;' .. package.path
vim.g.tandem_test_root = root
