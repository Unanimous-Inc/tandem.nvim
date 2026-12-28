#!/usr/bin/env fish
# Run the headless Neovim test suite.
#
# Each spec file in test/spec/ runs in its own headless Neovim with
# test/minimal_init.lua, so one spec cannot leak buffers, LSP clients or
# options into the next. The parser is built first if it is missing and a
# compiler and the tandem-treesitter checkout are available.
#
# Usage: scripts/test.fish [FILTER]
#
# FILTER is a substring of a spec file name: `scripts/test.fish indent` runs
# test/spec/indent_spec.lua only.

set -l here (realpath (dirname (status filename)))
set -l root (realpath $here/..)
set -l filter
set -l i 1
while test $i -le (count $argv)
    set -l arg $argv[$i]
    switch $arg
        case -h --help
            echo "usage: scripts/test.fish [FILTER]"
            exit 0
        case '-*'
            echo "test: unknown option: $arg" >&2
            exit 2
        case '*'
            if test -n "$filter"
                echo "test: unexpected argument: $arg" >&2
                exit 2
            end
            set filter $arg
    end
    set i (math $i + 1)
end

# The query files are a copy of tandem-treesitter's. A grammar that moves ahead
# of the copy breaks highlighting without failing any other check here, so the
# suite refuses to run while they differ.
set -l query_grammar
if set -q TANDEM_TREESITTER
    set query_grammar $TANDEM_TREESITTER
else if test -d $root/../tandem-treesitter
    set query_grammar (realpath $root/../tandem-treesitter)
end
if test -n "$query_grammar"; and test -d $query_grammar/queries
    if not fish $root/scripts/sync-queries.fish --check --treesitter $query_grammar >/dev/null
        echo "test: the query copies differ from $query_grammar; run scripts/sync-queries.fish" >&2
        exit 1
    end
end

if not test -f $root/parser/tandem.so
    set -l treesitter
    if set -q TANDEM_TREESITTER
        set treesitter $TANDEM_TREESITTER
    else if test -d $root/../tandem-treesitter
        set treesitter (realpath $root/../tandem-treesitter)
    end
    set -l cc
    for candidate in cc gcc clang
        if command -q $candidate
            set cc (command -s $candidate)
            break
        end
    end
    if test -n "$treesitter"; and test -f $treesitter/src/parser.c; and test -n "$cc"
        # The grammar carries an external scanner (src/scanner.c); a build
        # without it links but fails to load, which reads as no parser at all.
        set -l sources $treesitter/src/parser.c
        if test -f $treesitter/src/scanner.c
            set sources $sources $treesitter/src/scanner.c
        end
        echo "building parser/tandem.so from $treesitter"
        mkdir -p $root/parser
        $cc -O2 -fPIC -shared -I $treesitter/src $sources -o $root/parser/tandem.so
        if test $status -ne 0
            echo "test: parser build failed with $cc" >&2
            exit 2
        end
    end
end

if not test -f $root/parser/tandem.so
    echo "test: no parser/tandem.so; run scripts/install.fish --treesitter PATH first" >&2
    exit 2
end

set -l specs (find $root/test/spec -name '*_spec.lua' | sort)
if test -n "$filter"
    set -l pattern (string escape --style=regex -- $filter)
    set specs (string match -r -- ".*$pattern.*" $specs)
end
if test (count $specs) -eq 0
    echo "test: no spec matches '$filter'" >&2
    exit 2
end

set -l failed 0
set -l total 0
for spec in $specs
    set total (math $total + 1)
    echo "== "(basename $spec)
    nvim --headless -n -i NONE -u $root/test/minimal_init.lua -c "lua require('test.harness').run_file('$spec')" 2>&1
    set -l status_code $status
    if test $status_code -ne 0
        set failed (math $failed + 1)
    end
end

echo
if test $failed -eq 0
    echo "test: $total spec files passed"
    exit 0
else
    echo "test: $failed of $total spec files failed" >&2
    exit 1
end
