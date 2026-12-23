# tandem.nvim

Tandem (`.tdm`) support for Neovim: filetype, tree-sitter highlighting and
folding, a two-space indent, the canonical formatter on `gq`/`:TandemFormat`,
and diagnostics from `tdm-lsp`.

Tandem is [Unanimous-Inc/tandem](https://github.com/Unanimous-Inc/tandem); its
grammar, printer and checker are `tandem fmt`, `tandem check` and `tandem lint`.

Nothing here rewrites an existing Neovim config. The plugin installs into its
own package directory, the filetype comes from `ftdetect/`, and every piece
degrades on its own — no parser means no highlighting, no `tandem` binary means
no diagnostics and no formatting, and the file still opens and edits.

## Install

```fish
git clone https://github.com/Unanimous-Inc/tandem.nvim
cd tandem.nvim
git clone https://github.com/Unanimous-Inc/tandem-treesitter ../tandem-treesitter
scripts/install.fish
```

`scripts/install.fish`:

1. links the checkout into `~/.local/share/nvim/site/pack/tandem/start/tandem.nvim`,
   which is where Neovim looks for packages on startup;
2. compiles the tree-sitter parser out of the `tandem-treesitter` checkout into
   `parser/tandem.so` (the one step that needs a C compiler);
3. links `bin/tdm-fmt` and `bin/tdm-lsp` into `~/.local/bin`.

Flags: `--treesitter PATH` for a different grammar checkout, `--copy` to copy
the plugin instead of symlinking it, `--no-lsp-links` to skip the two commands.

Then open any `.tdm` file. `:TandemInfo` prints what is active:

```
filetype=tdm language=tandem parser=active lsp=running formatter=tdm-fmt
```

## What each piece is

| Piece | File | Does |
|---|---|---|
| filetype | `ftdetect/tdm.lua` | `.tdm` → filetype `tdm`, bridged to the `tandem` tree-sitter language |
| highlighting, folding | `queries/tandem/*.scm` | copied from [tandem-treesitter](https://github.com/Unanimous-Inc/tandem-treesitter) |
| buffer settings | `ftplugin/tdm.lua` | `// %s` comments, two-space indent, `foldmethod=expr`, `formatprg` |
| indent | `indent/tdm.lua` | bracket-depth indent, strings and comments stripped first |
| formatter | `bin/tdm-fmt` | stdin → `tandem fmt` → stdout, so `gq` and `:TandemFormat` work |
| diagnostics | `bin/tdm-lsp.mjs` | LSP over stdio: `tandem check` errors and `tandem lint` warnings |

`conform.nvim` is picked up automatically when it is installed, as the
formatter named `tandem`, so `formatters_by_ft = { tdm = { "tandem" } }` works.

## Configuration

```lua
require('tandem').setup({
  format_on_save = false,   -- true adds a BufWritePre hook for Tandem buffers
  lsp = true,               -- start tdm-lsp when a Tandem file opens
  formatter = nil,          -- e.g. { 'tdm-fmt' }, or a full path
  lsp_command = nil,        -- e.g. { 'node', '/path/to/bin/tdm-lsp.mjs' }
})
```

Setup is optional: the defaults are what is described above.

## The two commands, and what they want from the compiler

`bin/tdm-fmt` and `bin/tdm-lsp.mjs` exist because `tandem fmt` takes a path and
rewrites it in place, and `tandem check` prints `file:line:col: message` rather
than JSON. Both adapt to that shape today.

The shapes they were written to sit on, and will switch to when the compiler
grows them:

| Today | Wanted |
|---|---|
| `tandem fmt <file>` rewrites in place, nothing on stdout | **`tandem fmt` reads stdin, writes stdout** — `tdm-fmt` becomes `exec tandem fmt` |
| `tandem check <file>` writes `path:line:col: message` to stderr | **`tandem check --json`** with `{file, line, column, severity, code, message}` — `tdm-lsp` drops its regular expressions |
| `tandem lint <file>` writes `path:line:col: warning: message [code]` | same JSON shape, `severity: "warning"` |

Where the compiler lives: `$TANDEM_BIN`, then `tandem` on `$PATH`, then the
usual checkout paths (`~/projects/tandem/bin/tandem` and friends).

## Verify

```fish
scripts/verify.fish ~/Projects/tandem/examples/01-hello.tdm
```

Opens the file in a headless Neovim and prints the filetype, the parser, whether
the three query files loaded, how many highlight captures the query produced,
and the diagnostics the language server published. `--clean` runs it with no
user config at all, which proves the plugin needs nothing else.

## License

MIT.
