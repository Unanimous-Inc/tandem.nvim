#!/usr/bin/env fish
# Copy the three query files from the tandem-treesitter checkout into this
# plugin, which is where Neovim reads them from (queries/<language>/).
#
# The grammar repository is the one place the queries are edited; this keeps the
# plugin's copies identical to it, apart from a two-line header naming the
# source. Any header already in the source is stripped before the new one is
# written, so running this twice produces the same file and a source that
# already carries the header does not end up with two.
#
# Usage: scripts/sync-queries.fish [--treesitter PATH] [--check]
#
# --treesitter PATH  the tandem-treesitter checkout (default: ../tandem-treesitter)
# --check            write nothing; exit 1 if any copy is out of date

set -l here (realpath (dirname (status filename)))
set -l root (realpath $here/..)
set -l treesitter
set -l check 0

set -l i 1
while test $i -le (count $argv)
    set -l arg $argv[$i]
    switch $arg
        case --treesitter
            if test $i -ge (count $argv); or string match -q -- '-*' $argv[(math $i + 1)]
                echo "sync-queries: --treesitter needs a path" >&2
                exit 2
            end
            set -l value $argv[(math $i + 1)]
            set -l resolved (realpath $value 2>/dev/null)
            if test -z "$resolved"; or not test -d "$resolved"
                echo "sync-queries: no such treesitter directory: $value" >&2
                exit 2
            end
            set treesitter $resolved
            set i (math $i + 1)
        case --check
            set check 1
        case -h --help
            printf 'Usage: scripts/sync-queries.fish [--treesitter PATH] [--check]\n'
            exit 0
        case '*'
            echo "sync-queries: unknown option: $arg" >&2
            exit 2
    end
    set i (math $i + 1)
end

if test -z "$treesitter"
    if set -q TANDEM_TREESITTER
        set treesitter (realpath $TANDEM_TREESITTER 2>/dev/null)
    else if test -d $root/../tandem-treesitter
        set treesitter (realpath $root/../tandem-treesitter)
    end
end

if test -z "$treesitter"; or not test -d $treesitter/queries
    echo "sync-queries: no $treesitter/queries; pass --treesitter PATH" >&2
    exit 1
end

set -l names highlights folds injections
for name in $names
    if not test -f $treesitter/queries/$name.scm
        echo "sync-queries: missing $treesitter/queries/$name.scm" >&2
        exit 1
    end
end

set -l status_code 0
for name in $names
    set -l source $treesitter/queries/$name.scm
    set -l destination $root/queries/tandem/$name.scm
    set -l tmp (mktemp 2>/dev/null)
    if test -z "$tmp"; or not test -f "$tmp"
        echo "sync-queries: cannot create a temp file" >&2
        exit 1
    end
    printf '; Copied from Unanimous-Inc/tandem-treesitter queries/%s.scm.\n; Edit it there and re-run scripts/sync-queries.fish; this copy is what Neovim loads.\n' $name >$tmp
    sed -e '/^; Copied verbatim from Unanimous-Inc\/tandem-treesitter queries\//d' \
        -e '/^; Copied from Unanimous-Inc\/tandem-treesitter queries\//d' \
        -e '/^; Edit it there and re-run scripts\/sync-queries.fish/d' \
        $source >>$tmp
    if test $check -eq 1
        if test -f $destination; and cmp -s $tmp $destination
            echo "$destination: up to date"
        else
            echo "$destination: out of date" >&2
            set status_code 1
        end
        rm -f $tmp
    else
        mkdir -p $root/queries/tandem
        mv $tmp $destination
        echo "synced $destination"
    end
end
exit $status_code
