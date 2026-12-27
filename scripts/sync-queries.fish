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
# Usage: scripts/sync-queries.fish [--treesitter PATH]

set -l here (realpath (dirname (status filename)))
set -l root (realpath $here/..)
set -l treesitter

for i in (seq (count $argv))
    switch $argv[$i]
        case --treesitter
            set treesitter (realpath $argv[(math $i + 1)])
    end
end
if test -z "$treesitter"
    if set -q TANDEM_TREESITTER
        set treesitter (realpath $TANDEM_TREESITTER)
    else if test -d $root/../tandem-treesitter
        set treesitter (realpath $root/../tandem-treesitter)
    end
end

if not test -d $treesitter/queries
    echo "sync-queries: no $treesitter/queries" >&2
    exit 1
end

set -l names highlights folds injections
for name in $names
    if not test -f $treesitter/queries/$name.scm
        echo "sync-queries: missing $treesitter/queries/$name.scm" >&2
        exit 1
    end
end

mkdir -p $root/queries/tandem
for name in highlights folds injections
    set -l source $treesitter/queries/$name.scm
    set -l destination $root/queries/tandem/$name.scm
    printf '; Copied from Unanimous-Inc/tandem-treesitter queries/%s.scm.\n; Edit it there and re-run scripts/sync-queries.fish; this copy is what Neovim loads.\n' $name >$destination
    sed -e '/^; Copied verbatim from Unanimous-Inc\/tandem-treesitter queries\//d' \
        -e '/^; Copied from Unanimous-Inc\/tandem-treesitter queries\//d' \
        -e '/^; Edit it there and re-run scripts\/sync-queries.fish/d' \
        $source >>$destination
    echo "synced $destination"
end
