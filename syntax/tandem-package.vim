" Highlighting for package.tdm, the package manifest: `key = value` lines
" with `#` comments and double-quoted strings.

if exists('b:current_syntax')
  finish
endif

syntax match tandemPackageComment /^\s*#.*$/
syntax match tandemPackageKey /^\s*[A-Za-z_][A-Za-z0-9_]*\ze\s*=/
syntax match tandemPackageString /"[^"]*"/
syntax match tandemPackagePunct /[=\[\],]/

highlight default link tandemPackageComment Comment
highlight default link tandemPackageKey Identifier
highlight default link tandemPackageString String
highlight default link tandemPackagePunct Operator

let b:current_syntax = 'tandem-package'
