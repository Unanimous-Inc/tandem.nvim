# tandem.nvim

Tandem (`.tdm`) support for Neovim: syntax highlighting, folding, indentation,
the language's own formatter, and diagnostics — from a tree-sitter grammar built
out of [tandem-treesitter](https://github.com/Unanimous-Inc/tandem-treesitter)
and the compiler's own tools.

Tandem is [Unanimous-Inc/tandem](https://github.com/Unanimous-Inc/tandem): a
small statically-typed language in the shape of JavaScript, with `fn`, mandatory
semicolons and types.

![status](https://img.shields.io/badge/status-v0.1.0-blue)

**Docs status:** documents the plugin against Tandem 4.13.0 and
tandem-treesitter at `38c8571`, checked at `173dc8f`.

## Install

The parser has to be compiled for Neovim once. Two ways: let the plugin's own
install script do it, or drive it from your plugin manager.

### Option 1 — the script

```sh
git clone https://github.com/Unanimous-Inc/tandem.nvim
git clone https://github.com/Unanimous-Inc/tandem-treesitter
cd tandem.nvim && ./scripts/install.fish --treesitter ../tandem-treesitter
```

`scripts/install.fish` is a fish script (`#!/usr/bin/env fish`); on a shell
without fish, `fish ./scripts/install.fish` or do what it does by hand — it is
one `mkdir`, eight symlinks (six into the Neovim `site` tree, plus `tdm-fmt`
and `tdm-lsp` into `~/.local/bin`) and one `cc`.

It puts the plugin where Neovim reads `runtimepath` (`$XDG_DATA_HOME/nvim/site`
by default), builds `parser/tandem.so` from the grammar with `cc`, and links
`bin/tdm-fmt` and `bin/tdm-lsp.mjs` into `~/.local/bin`. It refuses to report
success without a parser, rejects unknown options, fails when `--treesitter` or
`--data-dir` has no value, and fails when `--treesitter` names a directory that
does not exist. `--copy` replaces a previous link install and linking replaces a
previous copy install; either mode fails if it cannot place a file or link.
Paths passed to the scripts are resolved from the directory you run them in.

### Option 2 — your plugin manager

lazy.nvim:

```lua
{
  'Unanimous-Inc/tandem.nvim',
  ft = 'tdm',
  build = function()
    -- build the parser once, into this plugin's own parser/ directory
    local grammar = vim.fn.expand('~/Projects/tandem-treesitter')
    if not vim.uv.fs_stat(grammar) then
      vim.notify('tandem.nvim: clone Unanimous-Inc/tandem-treesitter to ' .. grammar, vim.log.levels.ERROR)
      return
    end
    vim.fn.system({
      'cc', '-O2', '-fPIC', '-shared',
      '-I', grammar .. '/src',
      grammar .. '/src/parser.c',
      '-o', vim.fn.stdpath('data') .. '/site/parser/tandem.so',
    })
  end,
  config = function()
    require('tandem').setup({})
  end,
}
```

vim-plug:

```vim
Plug 'Unanimous-Inc/tandem.nvim', { 'for': 'tdm' }
```

Then build the parser once by hand, which is what both of the above end up
doing:

```sh
mkdir -p "${XDG_DATA_HOME:-$HOME/.local/share}/nvim/site/parser"
cc -O2 -fPIC -shared -I tandem-treesitter/src tandem-treesitter/src/parser.c \
   -o "${XDG_DATA_HOME:-$HOME/.local/share}/nvim/site/parser/tandem.so"
```

Neovim 0.9 or newer. `nvim-treesitter` is **not** required: the plugin ships its
queries and starts tree-sitter itself.

## What you get

| | |
|---|---|
| Filetype | `tdm`, from the extension, bridged to the tree-sitter language `tandem`; `package.tdm` is the manifest and gets `tandem-package` instead |
| Highlighting | keywords, types, functions, properties, literals, operators, builtins, `extern`/`unsafe`, `kind`/`is`, qualified types and accessors |
| Folding | `foldmethod=expr` over blocks, literals, argument and parameter lists, object/array patterns, and interface/extern parameter lists |
| Indent | bracket depth over blocks, parens and literals, matching `tandem fmt` for `} else {`, switch case bodies and arrow blocks; strings, templates, regexes and comments are skipped; two spaces |
| Comments | `// %s`; `/* */` for blocks |
| Formatting | `gq`, `:TandemFormat` (with an optional range), and `format_on_save` when you ask for it |
| Diagnostics | `tdm-lsp` over stdio: `tandem check` errors and `tandem lint` warnings, refreshed on every open document when a watched `.tdm` file changes; `:TandemCheck` and `:TandemLint` run them into quickfix |
| Build | `:TandemBuild [args...]` compiles the current saved `.tdm` file with `tandem build`, passing arguments before the file and streaming output into quickfix |
| Compiler output | `:TandemIr [args...]` and `:TandemAsm [args...]` print the IR (the own IR for a core-tier program; LLVM IR otherwise) or assembly for the current saved `.tdm` file in a scratch buffer |
| Packages | `:TandemPkg [args...]` resolves the current file's `package.tdm` with `tandem pkg` and shows the load order in a scratch buffer, or the package errors in quickfix |
| REPL | `:TandemRepl` opens `tandem repl` in a terminal split; `:TandemReplSend` sends the current line or a range to the session and `:TandemReplStop` ends it |
| Code actions | `tdm-lsp` quick fixes: rename an unused binding to `_name`, insert a missing `;` at the end of the previous line |
| LSP commands | `:TandemLspStart`, `:TandemLspStop` and `:TandemLspRestart` for the current Tandem buffer |
| Hover | `tdm-lsp` shows the declaration of the name under the cursor: a function signature, a class/interface/enum/type header, a `let`/`const` line, a parameter's `name: type`, the declaration an import names in the imported file, or the member a `.` accesses |
| Definition | `tdm-lsp` jumps to the declaration of the name under the cursor or the member a `.` accesses, in the same file or in the file an import names |
| Type definition | `tdm-lsp` jumps to the declaration of the type a symbol names: its annotation, the type it is built with `new`, or the class/interface/enum/type itself, in the same file or the file an import names |
| Implementation | `tdm-lsp` lists the classes that implement the interface under the cursor, or each implementing class's member of the same name for an interface member |
| Call hierarchy | `tdm-lsp` lists the callers of the function under the cursor and the calls it makes, across the workspace's `.tdm` files |
| Type hierarchy | `tdm-lsp` lists the supertypes and subtypes of the class, interface or enum under the cursor |
| References | `tdm-lsp` lists every use of the name under the cursor in the current file and, for an import, the imported file; `includeDeclaration` controls whether the declaration is included |
| Document highlights | `tdm-lsp` highlights the declaration and every use of the name under the cursor in the current file, marking the declaration as a write and uses as reads |
| Completion | `tdm-lsp` completes declarations in scope, imported bindings and Tandem keywords, filtered by the prefix before the cursor; after a `.` it completes the fields, methods and enum members of the receiver's type, inside an import source string it completes the `.tdm` files and folders of the directory the string names, and inside an import's braces the names the imported module exports |
| Document links | `tdm-lsp` links each import source string to the imported file, resolving `.tdm` and directory-index imports |
| Imports on rename | `tdm-lsp` rewrites an import source string when the file it names is renamed or moved, relative to the importing file and in the style the original used |
| Rename | `tdm-lsp` renames the name under the cursor and its uses: a local binding or parameter in the current file, a named import in the current file and the imported file, and an alias or default import only in the current file; `prepareRename` reports the range and placeholder |
| Document symbols | `tdm-lsp` lists top-level functions, classes, interfaces, enums, types, externs, `let`/`const` bindings and function parameters for the outline |
| Workspace symbols | `tdm-lsp` lists every top-level declaration in the workspace's `.tdm` files, filtered by the query, for `vim.lsp.buf.workspace_symbol()` |
| Signature help | `tdm-lsp` shows the signature of the function being called and the active parameter, including imported and `extern` functions |
| Inlay hints | `tdm-lsp` shows parameter names at call sites, skipping arguments that already use the parameter name |
| Semantic tokens | `tdm-lsp` advertises `semanticTokensProvider` and classifies identifiers as the declaration they name: functions, classes, interfaces, enums, types, parameters, variables (a `const` is `readonly`), members after a `.` as properties and namespace imports |
| Text objects | `af`/`if` function, `ac`/`ic` class, interface or enum, `a/` comment, in visual and operator-pending mode, from `queries/tandem/textobjects.scm` |

`:help tandem` is the reference for the same features: every `:Tandem`
command, the `setup()` options, the module functions and the filetypes the
plugin sets.

`:checkhealth tandem` prints one line per requirement — filetype, parser,
queries, formatter, language server, compiler — and every failing line names
the fix. It reports a parser file that exists but fails to load separately from
a missing parser, a missing or non-executable compiler, a `tandem --version`
that fails, and a `tdm-lsp` that needs `node` when `node` is not executable.
The formatter fix names `$TANDEM_FMT` and `setup({ formatter = ... })`.

Formatting an already-formatted buffer leaves it untouched. If the formatter
cannot be run, produces no output, or exits non-zero, `:TandemFormat` and `gq`
report the error and leave the buffer alone.

`tdm-lsp` offers quick fixes for two diagnostics. An `unused-binding` warning
renames the binding to `_name`, which the compiler's lint skips, instead of
deleting the declaration. A missing-semicolon error (`Expected ';' after ...`)
inserts `;` at the end of the previous non-empty line. Run
`vim.lsp.buf.code_action()` with the cursor on the diagnostic; Neovim 0.11 and
newer map `gra` to it.

Diagnostics refresh when a `.tdm` file changes on disk: on `initialize` the
server asks a client that supports dynamic registration to watch `**/*.tdm`
(`client/registerCapability` with `workspace/didChangeWatchedFiles`), and when
the client reports a watched-file change it re-runs `tandem check` and
`tandem lint` on every open document, so a file that imports the changed file
does not keep stale diagnostics. A client that cannot register watchers gets
no registration.

`tdm-lsp` answers hover and go-to-definition from the declarations in the
document: functions, classes, interfaces, enums, type aliases, `let`/`const`
bindings, `extern` functions and function parameters (scoped to the enclosing
function, innermost first). A name an import introduces resolves to its
declaration in the imported file, including the default export, and the hover
names the file it came from. Hover shows the declaration as a `tandem` code
block; definition returns the declaration's location. Run
`vim.lsp.buf.hover()` (`K`) and `vim.lsp.buf.definition()` (`gd`); both return
nothing for a name the server cannot find a declaration for.

After a `.`, hover and definition resolve the member on the type of the value
before the dot: in `v.add(v)` the receiver `v` is typed by its annotation and
`add` resolves to the member the class or interface declares, in the current
file or in the file that type is imported from. The hover shows the member's
declaration and names the imported file when the type came from an import; a
member the type does not declare, or a receiver whose type the server cannot
find, returns nothing.

`tdm-lsp` also answers `textDocument/typeDefinition`: the declaration of the
type the symbol under the cursor names. A `let`/`const` or parameter takes the
type from its annotation (`const v: Vec = …`), an unannotated binding takes
the type it is built with (`new Vec(…)`), and a class, interface, enum or type
alias names itself. The type may be declared in the current file or in the
file an import names, and a name with no type returns nothing. Run
`vim.lsp.buf.type_definition()`.

`tdm-lsp` also answers `textDocument/implementation`: with the cursor on an
interface's name it lists the classes that declare `implements` with that
interface, and with the cursor on an interface member it lists each
implementing class's member of the same name. Only the current file is
searched; a name that is not inside an interface, or an interface nobody
implements, returns nothing. Run `vim.lsp.buf.implementation()`.

`tdm-lsp` also answers `textDocument/prepareTypeHierarchy`,
`typeHierarchy/supertypes` and `typeHierarchy/subtypes`. With the cursor on a
class, interface or enum — by name, or on a name that refers to one — the
supertypes are what its `extends` and `implements` clauses name, resolved to
their declarations (an imported parent points at its own file), and the
subtypes are the classes in the file that extend or implement it. A leaf class
returns nothing. Run `vim.lsp.buf.typehierarchy('supertypes')` and
`vim.lsp.buf.typehierarchy('subtypes')`.

`tdm-lsp` also answers `textDocument/prepareCallHierarchy`,
`callHierarchy/incomingCalls` and `callHierarchy/outgoingCalls`. With the
cursor on a function or `extern` declaration, the callers are every call site
the server can resolve to it — in the current file and in the other `.tdm`
files of the workspace — and the calls are the ones its body makes, an
imported callee pointing at its own file. A caller is the enclosing function;
a call inside a class member names the class, because a method has no
declaration of its own. A binding or a type has no call hierarchy. Run
`vim.lsp.buf.incoming_calls()` and `vim.lsp.buf.outgoing_calls()` (Neovim
0.10 and newer).

`tdm-lsp` also answers `textDocument/references` and
`textDocument/documentSymbol`. References list every use of the name under the
cursor in the current file and, when the name comes from an import, in the
imported file; the declaration is included when the request asks for it.
Document symbols list the file's top-level declarations with their kinds and
ranges, with function parameters as children. Run
`vim.lsp.buf.references()` and `vim.lsp.buf.document_symbol()`.

`tdm-lsp` also answers `textDocument/documentHighlight` for the name under the
cursor: it returns the declaration and every use in the current file, marking
the declaration as a write (`kind = 3`) and uses as reads (`kind = 2`). For an
import it highlights the local binding and its uses in the current file,
including an alias, without reaching into the imported file. It returns
nothing for a name it cannot resolve or a namespace import.

`tdm-lsp` also answers `textDocument/completion` with the declarations in
scope (top-level declarations and the enclosing function's parameters and
locals), imported bindings, and Tandem keywords. Items carry their completion
kind and a detail line with the declaration signature, the import source, or
`keyword`; a scoped declaration wins when a name collides with a top-level
one. Items are filtered by the identifier prefix before the cursor, and a
missing file returns nothing.

After a `.` it lists the members of the receiver's type instead: the fields
and methods of a class or interface (and the enum's members), with the field
and method kinds. The receiver's type comes from its declaration — a
`let`/`const` annotation (`const v: Vec = …`), a parameter annotation, a
`new Type(…)`, or a class name used directly — and the type may be declared in
the current file or imported from another. The name after the dot filters the
list, and `completionProvider` declares `.` as a trigger character.

Inside an import source string (`import { Circle } from "./lib/…`) completion
lists the `.tdm` files and folders of the directory the string names, relative
to the importing file: folders first with a trailing `/`, then the `.tdm`
files, each replacing the string's text. What is typed after the last `/`
filters the list, a directory that does not exist returns an empty list, and
`/` is a completion trigger character too.

Inside an import's braces (`import { … } from "./lib/geometry.tdm"`) completion
lists the names the module exports — its functions, classes, interfaces, enums,
types and `let`/`const` bindings marked `export` — each with its kind and
signature. A declaration the module does not export is not offered, the name
typed after the brace or the last comma filters the list, and a module that
cannot be found returns an empty list.

`tdm-lsp` also answers `textDocument/documentLink` for import statements: each
import source string becomes a link to the imported file, resolving a missing
`.tdm` extension and a directory `index.tdm`. Several names imported from the
same statement share one link, and an import whose target cannot be found keeps
its range and tooltip without a target. A file with no imports returns an empty
list, and a missing file returns nothing.

`tdm-lsp` also answers `workspace/willRenameFiles`: when a `.tdm` file is
renamed or moved, every import source string in the workspace that resolved to
it is rewritten relative to the importing file — no `.tdm` when the original had
none, and the directory itself when the old target was an index. A rename of a
file nothing imports, or of a file that is not Tandem source, returns nothing.
Neovim sends the request from `vim.lsp.util.rename()`.

`tdm-lsp` also answers `textDocument/prepareRename` and
`textDocument/rename`. Prepare returns the identifier's range and placeholder,
or nothing for a name it cannot resolve. Rename validates the new name as an
identifier, collects the declaration and uses, and returns a workspace edit:
local bindings and parameters change in the current file; a named import
without an alias changes the imported declaration and its uses in both files;
an alias or default import changes only the current file. Run
`vim.lsp.buf.rename()`.

`tdm-lsp` also answers `textDocument/signatureHelp` inside a function call: it
shows the callee's signature and the active parameter, counting commas at the
call's own nesting level. It works for local, imported and `extern` functions
and returns nothing outside a call or for a name that is not a function. Run
`vim.lsp.buf.signature_help()`.

`tdm-lsp` also answers `textDocument/inlayHint` with parameter-name hints at
call sites: `add(1, 2)` shows `a:` and `b:` before the arguments, skipping an
argument that is already an identifier with the parameter's name. Hints work
for local, imported and `extern` functions, follow nested calls, and are
filtered to the requested range. Enable them with
`vim.lsp.inlay_hint.enable()` on Neovim 0.10 or newer.

`tdm-lsp` advertises `semanticTokensProvider` and answers
`textDocument/semanticTokens/full`: the identifiers of the document, each
classified as the declaration it names — a function, a class, an interface, an
enum, a type, a parameter or a variable — with `declaration` on the name at the
declaration and `readonly` on a `const`. A member after a `.` is a property, a
namespace import is a namespace, and a name the server cannot resolve is left
out. The legend lists the token types `namespace`, `class`, `enum`,
`interface`, `type`, `function`, `property`, `parameter` and `variable`, and
the modifiers `declaration` and `readonly`.

`tdm-lsp` also answers `workspace/symbol`: it lists every top-level
declaration in every `.tdm` file under the workspace root — functions,
`extern` functions, classes, interfaces, enums, types and `let`/`const`
bindings — as a name, its symbol kind and its location. The query filters
the names case-insensitively and an empty query lists them all. The walk
skips `node_modules`, `.git`, `target`, `dist`, `.venv` and `vendor`, an
open buffer's text wins over the file on disk, and a declaration inside a
function is not a workspace symbol. Run `vim.lsp.buf.workspace_symbol()`.

`:TandemInfo` prints one line for the current buffer: `filetype`, `language`,
`parser` (`active` or `missing`), `lsp` (`running`, `not started`, `off` or
`missing`), `lsp_command`, `formatter`, `formatter_source` and `compiler`
(`missing` when none is found). The same fields are available from
`require('tandem').info()` and formatted by `info_string()`.

## Requirements for the parts that need the compiler

Highlighting and folding need nothing but Neovim and the parser.

Formatting and diagnostics need the Tandem compiler, because they *are* the
compiler: `bin/tdm-fmt` runs `tandem fmt` and `bin/tdm-lsp.mjs` runs
`tandem check` and `tandem lint`. The plugin looks for it in this order:

1. `require('tandem').setup({ compiler = '/path/to/tandem' })`
2. `$TANDEM_BIN`
3. `vim.g.tandem_bin`
4. `tandem` on `$PATH`
5. `~/projects/tandem/bin/tandem`, `~/Projects/tandem/bin/tandem`,
   `~/.capy/projects/tandem/tandem/bin/tandem` and `~/tandem/bin/tandem`

`tdm-fmt` and `tdm-lsp` look at `$TANDEM_BIN`, then `tandem` on `$PATH`, then
the same checkout paths, and only use a candidate that is an executable file.
`tdm-fmt` reports a missing or non-executable compiler and a scratch file it
cannot create, and removes its scratch file whether the compiler succeeds or
fails.

`:checkhealth tandem` says which one it used.

Building the compiler is one line in the tandem repo: `make`.

## Configuration

```lua
require('tandem').setup({
  format_on_save = false,   -- true adds a BufWritePre hook for Tandem buffers
  lsp = true,               -- start tdm-lsp when a Tandem file opens
  formatter = nil,          -- e.g. { 'tdm-fmt' }, or a full path string
  lsp_command = nil,        -- e.g. { 'node', '/path/to/bin/tdm-lsp.mjs' }, or a full path string
  compiler = nil,           -- the tandem binary, if it is somewhere unusual
  textobjects = true,       -- af/if, ac/ic and a/ over the tree-sitter tree
})
```

Setup is optional; the defaults are what is described above. `formatter` and
`lsp_command` accept either a command list or a single executable path string;
an empty string is treated as unset. `setup({ lsp = false })` stops running
`tdm-lsp` clients, and
`setup({ lsp = true })` starts them again for open Tandem buffers. If a client
stops, the next attach starts a new one. `format_on_save = false` removes the
save hook and its augroup from open buffers, and the augroup is removed when the
buffer is deleted.

`:TandemLspStart`, `:TandemLspStop` and `:TandemLspRestart` start, stop or
restart `tdm-lsp` for the current Tandem buffer. They report when `lsp = false`
or no language server command is available.

`conform.nvim` is picked up automatically when it is installed, as the formatter
named `tandem`, so `formatters_by_ft = { tdm = { 'tandem' } }` works.

`gq` and `:TandemFormat` format the lines they are given, or the whole buffer
when no range is given; `:1,5TandemFormat` formats lines 1 to 5. A range is
sent to `tdm-fmt` as those lines, so a snippet that does not parse is left
unchanged. Vim's own text reflow is never used as a fallback.

## Text objects

`af`/`if` (functions: declarations, methods, function expressions, arrow
functions with a block or an expression body, and `extern` declarations),
`ac`/`ic` (classes, interfaces, enums) and `a/` (a comment, with adjacent `//`
lines read as one) select the innermost node of that kind containing the
cursor. They work in visual mode (`vaf`) and with an operator pending (`daf`,
`cif`, `ya/`); the `inside` forms drop the braces and the whitespace around
them.

`package.tdm` is the package manifest — `name = "..."` lines and `#` comments,
not Tandem source — so it gets the filetype `tandem-package`: `#` comments,
keys, strings and brackets are highlighted by `syntax/tandem-package.vim`, and
no parser, language server, formatter or text object attaches to it.
`:TandemPkg` still works from a manifest buffer.

The patterns are `queries/tandem/textobjects.scm` — the same set zed-tandem
ships — and the selection is `lua/tandem/textobjects.lua`, which needs nothing
beyond Neovim and the parser. `require('tandem').setup({ textobjects = false })`
removes the mappings from every Tandem buffer; a mapping of your own can call
`require('tandem.textobjects').select('function.around')`, and
`require('tandem.textobjects').range('class.inside')` returns the
`{ start_row, start_col, end_row, end_col }` of the object at the cursor.

## Statusline

`require('tandem').statusline()` returns a compact component for the current
buffer: `tdm`, plus `lsp` when a `tdm-lsp` client is attached, `fmt` when the
formatter is executable, `!parser` when the tree-sitter parser cannot load, and
`!compiler` when the Tandem compiler is missing or not executable. It returns
an empty string outside Tandem buffers, so it can be added globally:

```vim
set statusline+=%{v:lua.require'tandem'.statusline()}
```

## Running, checking and testing

`:TandemBuild [args...]` compiles the current saved `.tdm` file with
`tandem build [args] <file>`, passing compiler options such as `-O2` or
`-o path` before the file. It streams stdout and stderr into the quickfix list,
parses `file:line:col: message` lines into quickfix entries, opens the quickfix
window, and reports a non-zero exit. An unsaved or unnamed buffer or a
missing/non-executable compiler is reported before any job starts.

`:TandemPkg [args...]` runs `tandem pkg [args] <dir>` for the package directory
of the current file (the nearest ancestor with a `package.tdm`, else the file's
own directory). On success the load order is shown in a scratch buffer
(`filetype=tandem-pkg`), one `name\tentry` line per package. On failure the
`file:line: message` errors land in the quickfix list under `TandemPkg`, and
the quickfix window opens. A missing/non-executable compiler is reported before
the compiler runs.

`:TandemRepl` opens a terminal split running `tandem repl` in the current
file's package directory, so relative imports resolve the way they do for the
compiler. The session is the compiler's own: each line is compiled with
everything before it, so declarations persist and an expression's value is
printed. `:TandemReplSend` sends the current line, a range
(`:1,3TandemReplSend`) or a visual selection to the running session without
leaving the buffer, and `:TandemReplStop` ends it. A running session is
remembered until its process exits, so `:TandemRepl` focuses the terminal
instead of starting a second one. A missing/non-executable compiler is
reported before the terminal opens. `require('tandem').repl_start()`,
`repl_send(lines)`, `repl_stop()`, `repl_command()` and `repl_buf()` are the
same functions.

`:TandemIr [args...]` and `:TandemAsm [args...]` run `tandem ir [args] <file>`
and `tandem asm [args] <file>` on the current saved buffer and show the output
in a scratch buffer (`buftype=nofile`, `filetype=tandem-ir` or `tandem-asm`).
A non-zero exit reports the compiler output, and an unsaved or unnamed buffer
or a missing/non-executable compiler is reported before the compiler runs.

`:TandemRun [args...]` runs the current saved `.tdm` file with
`tandem run <file> [-- args]`; `:TandemTest [args...]` runs `tandem test` in
the project root (the nearest `.git` or `package.tdm`, else the file's
directory). Both stream stdout and stderr into the quickfix list, parse
`file:line:col: message` lines into quickfix entries, and open the quickfix
window. An unsaved buffer or a missing/non-executable compiler is reported
before any job starts.

`:TandemCheck [args...]` runs `tandem check [args] <file>` and `:TandemLint
[args...]` runs `tandem lint [args] <file>` on the current saved buffer. Both
stream stdout and stderr into the quickfix list, parse `file:line:col:
[warning: ]message` entries with error and warning types, and open the
quickfix window. An unsaved buffer or a missing/non-executable compiler is
reported before any job starts.

## How the two commands are shaped

They exist because `tandem fmt` takes a path and rewrites it in place, and
`tandem check` prints `file:line:col: message` rather than JSON. Each adapts to
that shape today, and each collapses to one line when the compiler grows the
shapes they were written for:

| Today | Wanted |
|---|---|
| `tandem fmt <file>` rewrites in place, nothing on stdout | `tandem fmt` reads stdin, writes stdout — `tdm-fmt` becomes `exec tandem fmt` |
| `tandem check <file>` writes `path:line:col: message` to stderr | `tandem check --json`, `{file, line, column, severity, code, message}` — `tdm-lsp` drops its regular expressions |

## The grammar

[Unanimous-Inc/tandem-treesitter](https://github.com/Unanimous-Inc/tandem-treesitter)
holds the grammar: `grammar.js`, the generated parser, and the three query
files, which this plugin carries a copy of (`scripts/sync-queries.fish` keeps
them identical, and `scripts/sync-queries.fish --check` exits 1 when a copy is
out of date). `scripts/test.fish` runs that check against the same grammar
checkout it would build the parser from and refuses to run the suite while a
copy differs, so a grammar that moved ahead of the queries cannot reach a
release quietly. `--treesitter` must name an existing directory; unknown options
and a missing value exit 2, and a temp file that cannot be created exits 1. It
is pinned to the language rather than to a version: the grammar is pre-1.0,
and a grammar that drifts from the compiler is worse than one that moves with
it.

## Verify an install

```sh
./scripts/verify.fish path/to/file.tdm
```

Opens the file in a headless Neovim and prints the filetype, which parser was
loaded, whether the queries loaded, how many highlight captures they produced,
and any diagnostics. It also prints `formatexpr`, `foldmethod`, the formatter
command and source, the compiler path, the language server command and the
capabilities the server advertises.
`--clean` runs it with no user config, which proves the plugin needs nothing
else; it may come before or after the file. `--help` prints the usage, an
unknown option exits 2, and paths with spaces work.

## Tests

The plugin has a headless test suite that needs no test framework: each spec
runs in its own `nvim --headless` with `test/minimal_init.lua`, which puts only
this plugin and Neovim's runtime on `runtimepath`.

```sh
./scripts/test.fish            # every spec
./scripts/test.fish format     # one spec, by substring
```

The suite builds `parser/tandem.so` first if it is missing, trying `cc`,
`gcc` and `clang`, and reports a build failure. The build compiles the
grammar's `src/scanner.c` beside `src/parser.c` when the checkout has one: a
parser built without its external scanner links but fails to load, which
Neovim reports as no parser at all. The suite also stops before any spec runs
when `queries/tandem` differs from the grammar's `queries/`, naming the file to
re-sync. The filter is a literal
substring; `--help` prints the usage, and an unknown option or extra argument
exits 2. The formatter and language server specs use fake executables, so they
do not need the Tandem compiler; the one test that runs the real `tdm-fmt`
skips itself when `tandem` is not on `$PATH`. The test suite itself needs
Neovim 0.10 or newer (it uses `vim.system`); the plugin supports 0.9.

## License

MIT, © ArtificialXDev.
