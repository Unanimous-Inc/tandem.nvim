#!/usr/bin/env fish
# Open a Tandem file in a headless Neovim and report what the plugin turned on.
#
# This is the check that the plugin is installed where Neovim loads plugins from
# and that the parser, the queries and the language server are live for a .tdm
# buffer -- not just that the files are on disk.
#
# Usage: scripts/verify.fish <file.tdm> [--clean]
#
# Without --clean it runs in the real environment, packages and user config
# included, which is what Shahzain's Neovim looks like. --clean runs it with no
# user config and only this plugin on the runtime path, which proves the plugin
# needs nothing else.

set -l here (realpath (dirname (status filename)))
set -l root (realpath $here/..)

if test (count $argv) -lt 1
    echo "usage: scripts/verify.fish <file.tdm> [--clean]" >&2
    exit 2
end

set -l file (realpath $argv[1])
if test -z "$file"; or not test -f "$file"
    echo "verify: no such file: $argv[1]" >&2
    exit 2
end
set -l clean 0
if contains -- --clean $argv
    set clean 1
end

if test $clean -eq 1
    nvim --headless --clean --cmd "set runtimepath+=$root" $file -c "source $root/scripts/probe.lua"
else
    nvim --headless $file -c "source $root/scripts/probe.lua"
end
exit $status
