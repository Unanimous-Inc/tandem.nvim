-- .tdm files are Tandem sources.
--
-- The filetype is `tdm`; the tree-sitter language is `tandem`. The two names
-- are bridged below with vim.treesitter.language.register, which is what makes
-- the parser, the queries in queries/tandem/ and vim.treesitter.foldexpr()
-- find each other without either side being renamed.
--
-- package.tdm is Tandem's package manifest: `name = "geometry"` lines, not a
-- program. It gets the same filetype because it is a Tandem file, and the
-- compiler treats it specially on its own.

vim.filetype.add({
  extension = { tdm = 'tdm' },
})
