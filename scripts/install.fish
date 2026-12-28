#!/usr/bin/env fish
# Install the Tandem plugin for Neovim, and nothing else.
#
# Where it goes, and why: ~/.local/share/nvim/site. That directory is on
# Neovim's 'runtimepath' in every configuration, including the one on this
# machine, which is LazyVim and resets 'packpath' to the system runtime -- so a
# plugin put in site/pack/*/start is never loaded here. The site directory
# itself is loaded, so each part of the plugin is linked into its own place
# there:
#
#   site/ftdetect/tdm.lua     the filetype
#   site/ftplugin/tdm.lua     buffer settings, highlighting, folding, LSP
#   site/ftplugin/tandem-package.lua  buffer settings for package.tdm
#   site/syntax/tandem-package.vim    highlighting for package.tdm
#   site/indent/tdm.lua       the indent expression
#   site/plugin/tandem.lua    :TandemFormat and :TandemInfo
#   site/lua/tandem           the module
#   site/queries/tandem       highlights, folds, injections
#   site/doc/tandem.txt       the :help documentation, with its tags
#   site/parser/tandem.so     the tree-sitter parser, built here
#
# It does not touch init.lua, init.vim, lua/plugins/* or any other config file.
#
# Usage:
#   scripts/install.fish [--treesitter PATH] [--data-dir DIR] [--copy] [--skip-parser] [--no-lsp-links]
#
# --treesitter    the tandem-treesitter checkout (default: ../tandem-treesitter)
# --data-dir      the Neovim data directory (default: $XDG_DATA_HOME/nvim or
#                 ~/.local/share/nvim); use it when 'runtimepath' points
#                 somewhere else, which `:echo &runtimepath` answers
# --copy          copy the files instead of symlinking them
# --skip-parser   install the text and leave the parser alone: for a machine
#                 with no C compiler, followed by copying tandem.so in from the
#                 machine that built it
#
# The parser build is the one step that needs a C compiler; everything else is
# text.

set -l here (realpath (dirname (status filename)))
set -l root (realpath $here/..)
set -l treesitter
set -l copy_mode 0
set -l link_tools 1
set -l build_parser 1
set -l data_dir

set -l i 1
while test $i -le (count $argv)
    set -l arg $argv[$i]
    switch $arg
        case --treesitter
            if test $i -ge (count $argv); or string match -q -- '-*' $argv[(math $i + 1)]
                echo "tdm-install: --treesitter needs a path" >&2
                exit 2
            end
            set -l value $argv[(math $i + 1)]
            set -l resolved (realpath $value 2>/dev/null)
            if test -z "$resolved"; or not test -d "$resolved"
                echo "tdm-install: no such treesitter directory: $value" >&2
                exit 2
            end
            set treesitter $resolved
            set i (math $i + 1)
        case --data-dir
            if test $i -ge (count $argv); or string match -q -- '-*' $argv[(math $i + 1)]
                echo "tdm-install: --data-dir needs a directory" >&2
                exit 2
            end
            set data_dir $argv[(math $i + 1)]
            set i (math $i + 1)
        case --copy
            set copy_mode 1
        case --skip-parser
            set build_parser 0
        case --no-lsp-links
            set link_tools 0
        case -h --help
            printf 'Usage: scripts/install.fish [--treesitter PATH] [--data-dir DIR] [--copy] [--skip-parser] [--no-lsp-links]\n'
            exit 0
        case '*'
            echo "tdm-install: unknown option: $arg" >&2
            exit 2
    end
    set i (math $i + 1)
end

if test -z "$treesitter"
    if set -q TANDEM_TREESITTER
        set treesitter (realpath $TANDEM_TREESITTER)
    else if test -d $root/../tandem-treesitter
        set treesitter (realpath $root/../tandem-treesitter)
    end
end

if test -z "$data_dir"
    if set -q XDG_DATA_HOME
        set data_dir $XDG_DATA_HOME/nvim
    else
        set data_dir $HOME/.local/share/nvim
    end
end

set -l site $data_dir/site
set -l extension so
switch (uname -s)
    case Darwin
        set extension dylib
end

echo "plugin:     $root"
echo "treesitter: $treesitter"
echo "into:       $site"

mkdir -p $site/ftdetect $site/ftplugin $site/indent $site/plugin $site/lua $site/queries $site/parser $site/doc $site/syntax

# ---- the text ------------------------------------------------------------

if test $copy_mode -eq 1
    rm -rf $site/ftdetect/tdm.lua $site/ftplugin/tdm.lua $site/ftplugin/tandem-package.lua $site/syntax/tandem-package.vim $site/indent/tdm.lua $site/plugin/tandem.lua
    rm -rf $site/lua/tandem $site/queries/tandem $site/doc/tandem.txt
    cp $root/ftdetect/tdm.lua $site/ftdetect/tdm.lua
    cp $root/ftplugin/tdm.lua $site/ftplugin/tdm.lua
    cp $root/ftplugin/tandem-package.lua $site/ftplugin/tandem-package.lua
    cp $root/syntax/tandem-package.vim $site/syntax/tandem-package.vim
    cp $root/indent/tdm.lua $site/indent/tdm.lua
    cp $root/plugin/tandem.lua $site/plugin/tandem.lua
    cp -r $root/lua/tandem $site/lua/tandem
    cp -r $root/queries/tandem $site/queries/tandem
    cp $root/doc/tandem.txt $site/doc/tandem.txt
    for path in ftdetect/tdm.lua ftplugin/tdm.lua ftplugin/tandem-package.lua syntax/tandem-package.vim indent/tdm.lua plugin/tandem.lua lua/tandem/init.lua queries/tandem/highlights.scm doc/tandem.txt
        if not test -f $site/$path
            echo "tdm-install: FAILED to copy $site/$path" >&2
            exit 1
        end
    end
    echo "copied the plugin"
else
    rm -rf $site/ftdetect/tdm.lua $site/ftplugin/tdm.lua $site/ftplugin/tandem-package.lua $site/syntax/tandem-package.vim $site/indent/tdm.lua $site/plugin/tandem.lua
    rm -rf $site/lua/tandem $site/queries/tandem $site/doc/tandem.txt
    ln -sf $root/ftdetect/tdm.lua $site/ftdetect/tdm.lua
    ln -sf $root/ftplugin/tdm.lua $site/ftplugin/tdm.lua
    ln -sf $root/ftplugin/tandem-package.lua $site/ftplugin/tandem-package.lua
    ln -sf $root/syntax/tandem-package.vim $site/syntax/tandem-package.vim
    ln -sf $root/indent/tdm.lua $site/indent/tdm.lua
    ln -sf $root/plugin/tandem.lua $site/plugin/tandem.lua
    ln -sfn $root/lua/tandem $site/lua/tandem
    ln -sfn $root/queries/tandem $site/queries/tandem
    ln -sf $root/doc/tandem.txt $site/doc/tandem.txt
    for path in ftdetect/tdm.lua ftplugin/tdm.lua ftplugin/tandem-package.lua syntax/tandem-package.vim indent/tdm.lua plugin/tandem.lua lua/tandem queries/tandem doc/tandem.txt
        if not test -L $site/$path
            echo "tdm-install: FAILED to link $site/$path" >&2
            exit 1
        end
    end
    echo "linked the plugin"
end

# ---- the help tags -------------------------------------------------------

# :help finds a plugin's documentation through the tags file beside it, so the
# install builds it. Neovim is doing the build; without one the text is still
# there and a plugin manager will tag it later.
if command -q nvim
    nvim --headless -c "helptags $site/doc" -c q 2>/dev/null
    if test -f $site/doc/tags
        echo "help tags at $site/doc/tags (:help tandem)"
    else
        echo "tdm-install: could not build $site/doc/tags; run :helptags $site/doc in Neovim" >&2
    end
else
    echo "note: no nvim on PATH; :helptags $site/doc builds the help tags"
end

# ---- the parser ----------------------------------------------------------

if test $build_parser -eq 1
    mkdir -p $root/parser

    if test -z "$treesitter"
        echo "tdm-install: no tandem-treesitter checkout; pass --treesitter PATH" >&2
        exit 1
    end
    if not test -f $treesitter/src/parser.c
        echo "tdm-install: no $treesitter/src/parser.c -- run tree-sitter generate in the grammar repo first" >&2
        exit 1
    end

    set -l cc
    for candidate in cc gcc clang
        if command -q $candidate
            set cc (command -s $candidate)
            break
        end
    end
    if test -z "$cc"
        echo "tdm-install: no C compiler (cc, gcc or clang); rerun with --skip-parser and copy parser/tandem.$extension in from the machine that builds" >&2
        exit 1
    end

    # The grammar carries an external scanner (src/scanner.c) for the tokens an
    # LR table cannot lex on its own. Without it the shared object links but
    # fails to load with `undefined symbol: tree_sitter_tandem_external_scanner_create`,
    # which Neovim reports as no parser at all.
    set -l sources $treesitter/src/parser.c
    if test -f $treesitter/src/scanner.c
        set sources $sources $treesitter/src/scanner.c
    end

    echo "building $root/parser/tandem.$extension with $cc"
    $cc -O2 -fPIC -shared -I $treesitter/src $sources -o $root/parser/tandem.$extension
    if test $status -ne 0
        echo "tdm-install: the parser did not compile" >&2
        exit 1
    end
end

# The parser is copied, not linked: Neovim loads it from the site directory and
# a missing copy there is exactly the half-install that reads as "it does not
# work, and it says nothing".
if test -f $root/parser/tandem.$extension
    cp -f $root/parser/tandem.$extension $site/parser/tandem.$extension
    if not test -f $site/parser/tandem.$extension
        echo "tdm-install: FAILED to place $site/parser/tandem.$extension" >&2
        exit 1
    end
    echo "parser at $site/parser/tandem.$extension ($(du -h $site/parser/tandem.$extension | cut -f1))"
else
    echo "" >&2
    echo "tdm-install: NO PARSER. $site/parser/tandem.$extension does not exist, so the filetype" >&2
    echo "  and the commands work but nothing is highlighted." >&2
    echo "  Fix: run scripts/install.fish on a machine with a C compiler, or copy" >&2
    echo "  parser/tandem.$extension in from one that has it, then rerun this script." >&2
    exit 1
end

# ---- the two commands ----------------------------------------------------

if test $link_tools -eq 1
    set -l bin $HOME/.local/bin
    mkdir -p $bin
    chmod +x $root/bin/tdm-fmt $root/bin/tdm-lsp.mjs
    ln -sf $root/bin/tdm-fmt $bin/tdm-fmt
    ln -sf $root/bin/tdm-lsp.mjs $bin/tdm-lsp
    echo "linked $bin/tdm-fmt and $bin/tdm-lsp"
    if not contains -- $bin $PATH
        echo "note: $bin is not on PATH; add it or call the scripts by path"
    end
end

echo
echo "done. open a .tdm file and run :TandemInfo to see what is active."
