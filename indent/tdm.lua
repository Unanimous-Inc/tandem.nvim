-- Filetype indent for Tandem (.tdm).
--
-- The expression lives in lua/tandem/indent.lua so it can be required as a
-- module and tested directly; this file only points 'indentexpr' at it.

vim.opt_local.indentexpr = require('tandem.indent').expr_string
