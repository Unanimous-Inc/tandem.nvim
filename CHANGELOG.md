# Changelog

## Unreleased

- a headless test suite (`scripts/test.fish`) covering filetype detection,
  buffer options, parser and query loading, formatter discovery and
  `format_buffer`, `tdm-lsp` diagnostics and formatting, `:checkhealth tandem`,
  the user commands, `scripts/verify.fish` and `scripts/install.fish`.

## v0.1.0

First release. Tandem (`.tdm`) support for Neovim:

- filetype `tdm`, detected from the extension, bridged to the tree-sitter
  language `tandem`;
- tree-sitter highlighting, folding and a bracket-depth indent;
- `//` comments, two-space indent, `gq` and `:TandemFormat` through the
  language's own printer;
- diagnostics and formatting from `tdm-lsp`, a small LSP over stdio that asks
  `tandem check`, `tandem lint` and `tandem fmt` rather than parsing anything
  itself;
- `:checkhealth tandem`, which names the fix on every failing line.

The grammar in [tandem-treesitter](https://github.com/Unanimous-Inc/tandem-treesitter)
is **pre-1.0**: Tandem is a young language and the grammar moves with it. The
plugin pins nothing, so `git pull` in the grammar directory plus
`scripts/install.fish` is the upgrade path, and a grammar change that breaks
highlighting is a bug worth reporting.

There is no `tandem` binary on `$PATH` for everyone: diagnostics and formatting
need the compiler (see the README). Highlighting and folding do not.
