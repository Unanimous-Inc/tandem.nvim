-- .tdm files are Tandem sources, and package.tdm is the package manifest.
--
-- The filetype is `tdm`; the tree-sitter language is `tandem`. The two names
-- are bridged with vim.treesitter.language.register, which is what makes the
-- parser, the queries in queries/tandem/ and vim.treesitter.foldexpr() find
-- each other without either side being renamed.
--
-- package.tdm is `name = "..."` lines and `#` comments, not Tandem source, so
-- it gets its own filetype and none of the Tandem machinery.
--
-- vim.filetype.add merges with whatever else the user has configured, so a
-- pattern or an extension someone set for `tdm` keeps working; nothing here
-- overwrites a filetype that is already set.

vim.filetype.add({
  extension = { tdm = 'tdm' },
  pattern = {
    ['package%.tdm'] = 'tandem-package',
    ['*/package%.tdm'] = 'tandem-package',
  },
})
