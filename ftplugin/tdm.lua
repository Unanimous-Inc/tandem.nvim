-- Buffer settings for Tandem (.tdm).
--
-- Tandem is JavaScript-shaped with three rules that change how a buffer should
-- behave:
--   * a semicolon ends every statement, so nothing depends on line breaks;
--   * `//` and `/* */` are the comment tokens, not `--` or `#`;
--   * the canonical layout is two spaces of indent (docs/tooling.md).
--
-- Folding and highlighting come from the tree-sitter parser. If the parser is
-- missing the buffer still opens and edits; only the tree features stay off.

vim.bo.commentstring = '// %s'
vim.bo.comments = '://'
vim.bo.textwidth = 100
vim.bo.suffixesadd = '.tdm'

vim.opt_local.expandtab = true
vim.opt_local.shiftwidth = 2
vim.opt_local.softtabstop = 2
vim.opt_local.tabstop = 2
vim.opt_local.indentexpr = "v:lua.require'tandem.indent'.expr()"
vim.opt_local.foldmethod = 'expr'
vim.opt_local.foldexpr = 'v:lua.vim.treesitter.foldexpr()'
vim.opt_local.foldlevel = 99

-- `gq` and `:Format` go through the canonical printer.
vim.bo.formatexpr = "v:lua.require'tandem'.format_expr()"
vim.bo.formatprg = require('tandem').formatter_command_string()

require('tandem').attach(vim.api.nvim_get_current_buf())
