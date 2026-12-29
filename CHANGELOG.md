# Changelog

## Unreleased

- the README describes `:TandemIr` as `tandem ir` now behaves: the own IR for
  a core-tier program and LLVM IR otherwise, not LLVM IR alone
- `tdm-lsp` advertises `workspace.fileOperations.willRename` and answers
  `workspace/willRenameFiles`: when a `.tdm` file is renamed or moved, every
  import source string in the workspace that resolved to the old path is
  rewritten relative to the importing file, without `.tdm` when the original
  had none and to the directory itself when the old target was an index. A
  rename nothing imports, or of a file that is not Tandem source, changes
  nothing.
- `package.tdm` is the package manifest, not Tandem source: it gets the filetype
  `tandem-package`, with `#` comments, keys, strings and brackets highlighted by
  `syntax/tandem-package.vim`, and no parser, language server, formatter or text
  objects attach to it. `:TandemPkg` still works from a manifest buffer.
- `:help tandem` documents the plugin: every `:Tandem` command, the `setup()`
  options, the module functions, the filetypes and the text objects.
  `scripts/install.fish` installs `doc/tandem.txt` and builds its tags.
- `tdm-lsp` advertises `semanticTokensProvider` and answers
  `textDocument/semanticTokens/full`: every identifier in the document is
  classified as the declaration it names (function, class, interface, enum,
  type, parameter or variable), the declaration's own name carries the
  `declaration` modifier, a `const` is a `readonly` variable, a member after a
  `.` is a property, a namespace import is a namespace, and a name the server
  cannot resolve is left out. The legend names nine token types and two
  modifiers.
- `tdm-lsp` completes the names an imported module exports inside an import's
  braces: the exported functions, classes, interfaces, enums, types and
  bindings of the file the import names (a directory index included), each with
  its kind and signature, filtered by the name typed after the brace or the
  last comma. A module that cannot be found returns an empty list.
- `:TandemRepl` opens `tandem repl` in a terminal split for the current file's
  package directory, `:TandemReplSend` sends the current line or a range to
  the running session and `:TandemReplStop` ends it. `tandem.repl_start`,
  `tandem.repl_send`, `tandem.repl_stop`, `tandem.repl_command` and
  `tandem.repl_buf` expose the same session.
- `tdm-lsp` completes the path inside an import source string: the `.tdm`
  files and folders of the directory the string names, relative to the
  importing file (folders first, each replacing the string's text), filtered by
  what is typed after the last `/`. A directory that does not exist returns an
  empty list, and `/` joins `.` as a completion trigger character.
- `tdm-lsp` advertises `typeHierarchyProvider` and answers
  `textDocument/prepareTypeHierarchy`, `typeHierarchy/supertypes` and
  `typeHierarchy/subtypes`: the class, interface or enum a name refers to, the
  declarations its `extends` and `implements` clauses name (an imported parent
  pointing at its own file), and the classes in the file that extend or
  implement it. A member or a binding prepares nothing and a leaf class has no
  subtypes. `scripts/probe.lua` reports `typeHierarchyProvider`.
- tests for the capability and the prepared item, the supertypes of a class
  that both extends and implements, the subtypes of an interface, and the
  subtypes of a base class and of a leaf.
- `tdm-lsp` resolves a member after a `.` for hover and definition: the
  receiver's type is read from its annotation, and the member the type declares
  is found in the current file or in the file that type is imported from. The
  hover shows the member's declaration and the imported file, and a member the
  type does not declare returns nothing.
- `tdm-lsp` refreshes every open document's diagnostics when a `.tdm` file
  changes on disk: on `initialize` it records whether the client accepts
  dynamic file watchers, asks such a client to watch `**/*.tdm`
  (`client/registerCapability` with `workspace/didChangeWatchedFiles`), and on
  `workspace/didChangeWatchedFiles` re-runs `tandem check` and `tandem lint`
  for each open document. A client that cannot register watchers gets no
  registration, and a response to the server's own request is ignored.
- `tdm-lsp` advertises `callHierarchyProvider` and answers
  `textDocument/prepareCallHierarchy`, `callHierarchy/incomingCalls` and
  `callHierarchy/outgoingCalls`: the callers of a function (every call site
  the server can resolve to it, in the current file and in the workspace's
  other `.tdm` files) and the calls its body makes, with an imported callee
  pointing at its own file. A caller is the enclosing function, or the class
  whose member makes the call. A binding or a type prepares nothing.
  `scripts/probe.lua` reports `callHierarchyProvider`.
- tests for the capability, the prepared item, callers in one file, callees
  with an import, and a caller in a file that imports the function.
- `tdm-lsp` advertises `implementationProvider` and answers
  `textDocument/implementation`: on an interface's name it lists the classes
  that declare `implements` with that interface, and on an interface member it
  lists each implementing class's member of the same name. Only the current
  file is searched; a name outside an interface, or an interface nobody
  implements, returns nothing. `scripts/probe.lua` reports
  `implementationProvider`.
- `tdm-lsp` advertises `typeDefinitionProvider` and answers
  `textDocument/typeDefinition` with the declaration of the type a symbol
  names: the annotation on a `let`/`const` or parameter, the type a binding is
  built with (`new Type(...)`), or the class, interface, enum or type itself.
  The type may be declared in the current file or in the file an import names,
  and a name with no type returns nothing. `scripts/probe.lua` reports
  `typeDefinitionProvider`.
- `tdm-lsp` completes the members of a type after a `.`: the fields and methods
  of a class or interface and an enum's members, with their completion kinds.
  The receiver's type comes from a `let`/`const` or parameter annotation, a
  `new Type(...)`, or a class name used directly, and the type may be declared
  in the current file or imported from another. The name after the dot filters
  the list, and `completionProvider` now declares `.` as a trigger character.
- text objects over the tree-sitter tree: `af`/`if` for functions
  (declarations, methods, function expressions, arrow functions with a block
  or an expression body, `extern` declarations), `ac`/`ic` for classes,
  interfaces and enums, and `a/` for a comment with adjacent `//` lines read
  as one. They work in visual mode and with an operator pending; the `inside`
  forms drop the braces and the whitespace around them. The patterns are
  `queries/tandem/textobjects.scm`, matching zed-tandem's set, and
  `setup({ textobjects = false })` removes the mappings.
- `:checkhealth tandem` and `scripts/verify.fish` report the textobjects query
  next to the three synced ones.
- tests for the ranges of every capture, for the mappings in visual and
  operator-pending mode, and for the option that removes them.
- `:TandemPkg [args...]` resolves the current file's package directory (nearest
  ancestor with a `package.tdm`, else the file's directory) with `tandem pkg`.
  On success the load order opens in a scratch buffer (`filetype=tandem-pkg`);
  on failure the `file:line: message` errors go into quickfix under
  `TandemPkg` and the quickfix window opens. A missing/non-executable compiler
  is reported before the compiler runs.
- `tdm-lsp` advertises `workspaceSymbolProvider` and answers `workspace/symbol`
  with every top-level declaration in the workspace's `.tdm` files: a name,
  its symbol kind and its location. The query filters the names
  case-insensitively, an open buffer's text wins over the file on disk, a
  declaration inside a function is left out, and the walk skips
  `node_modules`, `.git`, `target`, `dist`, `.venv` and `vendor`.
  `scripts/probe.lua` reports `workspaceSymbolProvider`.
- `:TandemIr [args...]` and `:TandemAsm [args...]` run `tandem ir` and
  `tandem asm` on the current saved buffer, passing arguments before the file,
  and show the output in a scratch buffer with `filetype=tandem-ir` or
  `tandem-asm`. A non-zero exit reports the compiler output, and an unsaved or
  unnamed buffer or a missing/non-executable compiler is reported before the
  compiler runs.
- `scripts/install.fish` and `scripts/test.fish` compile the grammar's external
  scanner (`src/scanner.c`) beside `src/parser.c`. Since tandem-treesitter
  gained a scanner, a parser built without it linked and then failed to load
  (`undefined symbol: tree_sitter_tandem_external_scanner_create`), which
  Neovim reports as no parser at all. Grammars with no scanner build as before.
- the query copies move to tandem-treesitter `38c8571`: `this` is an identifier
  in the current grammar and no longer a node, so the old `highlights.scm`
  raised `Invalid node type "this"` at every `.tdm` open, and the `abstract`
  and `switch_default`/`export_statement` `default` handling and the corrected
  `call_expression` patterns come with it.
- `scripts/test.fish` runs `scripts/sync-queries.fish --check` against the
  grammar checkout it would build from and exits 1 when the copies differ, so
  the drift that broke highlighting cannot come back quietly.
- tests for both: the install spec records the compiler's arguments and
  asserts the scanner is passed only when the grammar has one, and the scripts
  spec covers the suite's scanner build and the drift guard refusing a stale
  copy.
- `:TandemBuild [args...]` compiles the current saved `.tdm` file with
  `tandem build [args] <file>`, passing compiler options before the file,
  streaming stdout and stderr into the quickfix list, parsing
  `file:line:col: message` entries, opening the quickfix window, and reporting
  a non-zero exit. An unsaved or unnamed buffer or a missing/non-executable
  compiler is reported before any job starts.
- `tdm-lsp` advertises `documentLinkProvider` and answers
  `textDocument/documentLink` for import source strings, resolving `.tdm` and
  directory-index imports to the imported file. Several names imported from
  one statement share a link, an unresolved import keeps its range and tooltip
  without a target, a file with no imports returns an empty list, and a
  missing file returns nothing. `scripts/probe.lua` reports
  `documentLinkProvider`.
- `tdm-lsp` advertises `completionProvider` and answers
  `textDocument/completion` with declarations in scope, imported bindings and
  Tandem keywords. Items carry completion kinds and details (signature, import
  source or `keyword`), scoped declarations win on name collisions, and items
  are filtered by the identifier prefix before the cursor. A missing file
  returns nothing. `scripts/probe.lua` reports `completionProvider`.
- `tdm-lsp` advertises `documentHighlightProvider` and answers
  `textDocument/documentHighlight` with the declaration and every use of the
  name under the cursor in the current file, marking the declaration as a
  write and uses as reads. Imports highlight the local binding and its uses in
  the current file, including aliases, without editing the imported file;
  unresolvable names and namespace imports return nothing.
  `scripts/probe.lua` reports `documentHighlightProvider`.
- `tdm-lsp` advertises `renameProvider` with `prepareProvider` and answers
  `textDocument/prepareRename` and `textDocument/rename`. Prepare returns the
  identifier's range and placeholder, or nothing for an unresolvable name.
  Rename validates the new name as an identifier and returns a workspace edit:
  local bindings and parameters change in the current file, a named import
  without an alias changes the imported declaration and its uses in both
  files, and an alias or default import changes only the current file.
  `scripts/probe.lua` reports `renameProvider`.
- `tdm-lsp` advertises `hoverProvider` and `definitionProvider` and answers
  `textDocument/hover` and `textDocument/definition` from the declarations in
  the document: functions, classes, interfaces, enums, type aliases,
  `let`/`const` bindings, `extern` functions and function parameters (scoped to
  the enclosing function, innermost first). A name an import introduces
  resolves to its declaration in the imported file, including the default
  export; hover shows the declaration as a `tandem` code block and names the
  imported file, and definition returns the declaration's location.
- `tdm-lsp` advertises `referencesProvider` and `documentSymbolProvider` and
  answers `textDocument/references` and `textDocument/documentSymbol`.
  References cover the current file and, for an import, the imported file, with
  `includeDeclaration` respected. Document symbols list top-level declarations
  with their kinds and ranges, with function parameters as children. An
  `extern fn` no longer produces a duplicate declaration. `scripts/verify.fish`
  now prints the capabilities `tdm-lsp` advertises.
- `tdm-lsp` advertises `signatureHelpProvider` and answers
  `textDocument/signatureHelp` inside a function call: it shows the callee's
  signature and the active parameter, counting commas at the call's own nesting
  level, for local, imported and `extern` functions. It returns nothing outside
  a call or for a non-function callee.
- `tdm-lsp` advertises `inlayHintProvider` and answers `textDocument/inlayHint`
  with parameter-name hints at call sites, skipping arguments that already use
  the parameter name. Hints cover local, imported and `extern` functions,
  nested calls, and the requested range.
- `tdm-lsp` advertises `codeActionProvider` and answers
  `textDocument/codeAction` with quick fixes: an `unused-binding` warning
  renames the binding to `_name` (the lint skips names that start with an
  underscore), and a missing-semicolon error inserts `;` at the end of the
  previous non-empty line. The server keeps the diagnostics it last published,
  so a request without `context.diagnostics` still finds the fixes in range,
  and it filters by `context.only`.
- a headless test suite (`scripts/test.fish`) covering filetype detection,
  buffer options, parser and query loading, formatter discovery and
  `format_buffer`, `tdm-lsp` diagnostics and formatting, `:checkhealth tandem`,
  the user commands, `scripts/verify.fish` and `scripts/install.fish`.
- indentation now loads: `indentexpr` pointed at `tandem.indent`, which did not
  exist, so `=` and new lines never indented. The expression lives in
  `lua/tandem/indent.lua` and matches `tandem fmt` for `} else {`, switch case
  bodies, arrow blocks, destructuring, block comments, template literals,
  strings and regular expressions.
- `gq` and `:TandemFormat` now format only the range they are given, and
  `:TandemFormat` accepts a range. `format_expr` returns 0, so Vim no longer
  falls back to its own text reflow after the formatter runs; a leading blank
  line from the formatter is kept, and formatting a non-current or unmodifiable
  buffer is safe.
- `format_buffer` leaves an already-formatted buffer unmodified, and reports a
  missing, empty, non-spawning or silent formatter instead of raising or
  emptying the buffer.
- `scripts/probe.lua` reports `formatexpr` instead of the removed `formatprg`,
  plus `foldmethod`, the formatter command and source, the compiler path and
  the language server command.
- `scripts/sync-queries.fish` is idempotent: it strips any header already in
  the source before writing its own, so `queries/tandem/highlights.scm` no
  longer carries a duplicated header. It resolves `--treesitter` from the
  caller's directory instead of changing it, fails on a missing query source,
  lets `--treesitter` win over `$TANDEM_TREESITTER`, and has `--check` to report
  out-of-date copies without writing.
- `scripts/install.fish`, `scripts/verify.fish` and `scripts/test.fish` resolve
  relative paths from the caller's directory instead of changing it.
  `install.fish` lets `--treesitter` win over `$TANDEM_TREESITTER`, fails when
  `--treesitter` or `--data-dir` has no value, and names a missing grammar
  checkout; `verify.fish` fails clearly when the file does not exist.
- the plugin uses the Neovim 0.9 health, LSP and fs APIs when the newer ones
  are absent, so the README's 0.9 minimum holds; `:checkhealth tandem` now also
  checks the injections query.
- `tdm-lsp` no longer exits on a missing file, a malformed `file://` URI or a
  malformed request: formatting returns no edit, a bad request gets a JSON-RPC
  error, and the server keeps running. Formatting uses a private scratch
  directory, and compiler discovery skips non-executable candidates and checks
  the `~/.capy` and `~/tandem` checkouts. `compiler_path()` now honors
  `$TANDEM_BIN` and the same checkouts, matching the README.
- `:checkhealth tandem` reports a missing or non-executable compiler, a failing
  `tandem --version`, and a `tdm-lsp` that needs `node` when `node` is not
  executable, each with the fix; previously a missing compiler printed no line
  and the bundled formatter still read as ok.
- `scripts/install.fish` rejects unknown options, treats a following flag as a
  missing `--treesitter` or `--data-dir` value, and fails when `--treesitter`
  names a directory that does not exist instead of falling back to the default
  checkout.
- `bin/tdm-fmt` reports a missing or non-executable compiler and a scratch file
  it cannot create, exits with the compiler's status, and removes the scratch
  file on success and failure.
- `scripts/verify.fish` accepts `--clean` before or after the file, prints usage
  for `--help`, rejects unknown options, runs Neovim without swap or shada
  files, handles paths with spaces, and exits 1 with the error when the probe
  fails instead of leaving Neovim open.
- `scripts/install.fish` replaces a previous link install when run with
  `--copy` and a previous copy install when linking, and fails when a file or
  link cannot be placed instead of reporting success.
- `start_lsp` restarts `tdm-lsp` when the previous client is gone and does not
  start a second client while one is running; `setup({ lsp = false })` stops
  running clients and `setup({ lsp = true })` starts them again.
- `scripts/sync-queries.fish` rejects unknown options, treats a following flag
  as a missing `--treesitter` value, fails when `--treesitter` names a missing
  directory instead of falling back, and fails when it cannot create a temp
  file.
- `scripts/test.fish` tries `cc`, `gcc` and `clang` when building the parser,
  reports a build failure, matches the filter literally, prints usage for
  `--help`, and rejects unknown options and extra arguments.
- `format_on_save = false` removes the save hook and its augroup from open
  Tandem buffers, and the augroup is removed when the buffer is deleted.
- `:TandemInfo` now reports the compiler path (`missing` when none is found),
  where the formatter came from, and the language server state and command.
  The line is built by `tandem.info()` and `tandem.info_string()`, so the
  fields can be read without parsing the printed text.
- `:checkhealth tandem` reports a parser file that exists but fails to load
  separately from a missing parser, includes the load error, and names
  `$TANDEM_FMT` and `setup({ formatter = ... })` as the formatter fix instead
  of pointing at `$TANDEM_BIN`.
- the query copies are synced from tandem-treesitter main (`6f6f509`):
  `kind`/`is` operators, qualified types, `get`/`set` accessors, shorthand
  pattern bindings, `extern` declarations, `unsafe` blocks, interface
  parameter markers, and folds for object/array patterns and interface/extern
  parameter lists.
- `tandem.statusline()` returns a compact statusline component for Tandem
  buffers (`tdm`, `lsp`, `fmt`, `!parser`, `!compiler`) and an empty string
  elsewhere.
- `:TandemRun` and `:TandemTest` run the current file with `tandem run` or the
  project test suite with `tandem test`, stream stdout/stderr into the
  quickfix list, parse `file:line:col: message` entries, and report an unsaved
  buffer or missing compiler before starting.
- `setup({ formatter = ... })` and `setup({ lsp_command = ... })` accept a
  single executable path string as well as a command list; an empty string is
  treated as unset. Previously a formatter path string made `:TandemFormat`
  report `formatter not executable` and `formatter_command_string()` raise.
- `:TandemCheck` and `:TandemLint` run `tandem check` and `tandem lint` on the
  current saved buffer, stream output into the quickfix list, parse
  `file:line:col: [warning: ]message` entries with error and warning types, and
  open the quickfix window. An unsaved buffer or missing compiler is reported
  before any job starts, and a non-zero check exit is not reported as an error.
- `:TandemLspStart`, `:TandemLspStop` and `:TandemLspRestart` start, stop or
  restart `tdm-lsp` for the current Tandem buffer. `start_lsp` now returns the
  client id or an error, and `stop_lsp`/`restart_lsp` are available from the
  module.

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
