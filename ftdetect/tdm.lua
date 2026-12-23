-- .tdm files are Tandem sources.
--
-- The filetype is `tdm`; the tree-sitter language is `tandem`. The two names
-- are bridged with vim.treesitter.language.register, which is what makes the
-- parser, the queries in queries/tandem/ and vim.treesitter.foldexpr() find
-- each other without either side being renamed.
--
-- vim.filetype.add merges with whatever else the user has configured, so a
-- pattern or an extension someone set for `tdm` keeps working; nothing here
-- overwrites a filetype that is already set.

vim.filetype.add({
  extension = { tdm = 'tdm' },
})
