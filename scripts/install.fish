#!/usr/bin/env fish
# Install the Tandem plugin for Neovim, and nothing else.
#
# What it does, in order:
#   1. symlinks this checkout into Neovim's own site pack
#      (~/.local/share/nvim/site/pack/tandem/start/tandem.nvim), so Neovim
#      loads it on start without a line in any config file;
#   2. builds the tree-sitter parser for Tandem out of the tandem-treesitter
#      checkout into parser/tandem.so, which is the file Neovim loads for the
#      `tandem` language;
#   3. links bin/tdm-fmt and bin/tdm-lsp into ~/.local/bin when that directory
#      is on PATH, so Zed and Neovim can both call them by name.
#
# It does not touch init.lua, init.vim or any other config file.
#
# Usage:
#   scripts/install.fish [--treesitter PATH] [--no-lsp-links] [--copy]
#
# --treesitter  the tandem-treesitter checkout (default: ../tandem-treesitter)
# --copy        copy the plugin instead of symlinking it; use when the checkout
#               is somewhere Neovim cannot follow
#
# The parser build needs a C compiler. That is the one step that must run on a
# machine that compiles; everything else is text.

set -l here (cd (dirname (status filename)); and pwd)
set -l root (realpath $here/..)
set -l treesitter (realpath $root/../tandem-treesitter)
set -l copy_mode 0
set -l link_tools 1

set -l argv (commandline -opc) $argv
for i in (seq (count $argv))
    switch $argv[$i]
        case --treesitter
            set treesitter (realpath $argv[(math $i + 1)])
        case --copy
            set copy_mode 1
        case --no-lsp-links
            set link_tools 0
        case -h --help
            printf 'Usage: scripts/install.fish [--treesitter PATH] [--copy] [--no-lsp-links]\n'
            exit 0
    end
end

if set -q TANDEM_TREESITTER
    set treesitter (realpath $TANDEM_TREESITTER)
end

set -l pack (set -q XDG_DATA_HOME; and echo $XDG_DATA_HOME; or echo $HOME/.local/share)/nvim/site/pack/tandem/start
set -l target $pack/tandem.nvim

echo "plugin:     $root"
echo "treesitter: $treesitter"
echo "into:       $target"

mkdir -p $pack

if test $copy_mode -eq 1
    if test -e $target
        rm -rf $target
    end
    mkdir -p $target
    for entry in ftdetect ftplugin indent lua plugin queries bin scripts README.md LICENSE
        if test -e $root/$entry
            cp -r $root/$entry $target/
        end
    end
    echo "copied the plugin"
else
    if test -L $target -o -e $target
        rm -rf $target
    end
    ln -s $root $target
    echo "linked the plugin"
end

# ---- the parser ----------------------------------------------------------

set -l parser_dir $target/parser
mkdir -p $parser_dir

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
    echo "tdm-install: no C compiler (cc, gcc or clang); the plugin is installed but has no parser" >&2
    exit 1
end

set -l extension so
switch (uname -s)
    case Darwin
        set extension dylib
end

echo "building $parser_dir/tandem.$extension with $cc"
$cc -O2 -fPIC -shared -I $treesitter/src $treesitter/src/parser.c -o $parser_dir/tandem.$extension
if test $status -ne 0
    echo "tdm-install: the parser did not compile" >&2
    exit 1
end
echo "built $parser_dir/tandem.$extension"

# ---- the two commands ----------------------------------------------------

if test $link_tools -eq 1
    set -l bin (set -q XDG_BIN_HOME; and echo $XDG_BIN_HOME; or echo $HOME/.local/bin)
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
