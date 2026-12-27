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

set -l file
set -l clean 0
set -l i 1
while test $i -le (count $argv)
    set -l arg $argv[$i]
    switch $arg
        case -h --help
            echo "usage: scripts/verify.fish <file.tdm> [--clean]"
            exit 0
        case --clean
            set clean 1
        case '-*'
            echo "verify: unknown option: $arg" >&2
            exit 2
        case '*'
            if test -n "$file"
                echo "verify: unexpected argument: $arg" >&2
                exit 2
            end
            set file $arg
    end
    set i (math $i + 1)
end

if test -z "$file"
    echo "usage: scripts/verify.fish <file.tdm> [--clean]" >&2
    exit 2
end

set -l resolved (realpath $file 2>/dev/null)
if test -z "$resolved"; or not test -f "$resolved"
    echo "verify: no such file: $file" >&2
    exit 2
end
set file $resolved

set -lx TANDEM_VERIFY_ROOT $root
set -l probe "lua local ok, err = pcall(dofile, vim.env.TANDEM_VERIFY_ROOT .. '/scripts/probe.lua'); if not ok then io.stderr:write(tostring(err) .. '\\n'); vim.cmd('cq') end"
if test $clean -eq 1
    nvim --headless -n -i NONE --clean --cmd "lua vim.opt.runtimepath:append(vim.env.TANDEM_VERIFY_ROOT)" $file -c $probe
else
    nvim --headless -n -i NONE $file -c $probe
end
exit $status
