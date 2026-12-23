#!/usr/bin/env fish
# Copy the three query files from the tandem-treesitter checkout into this
# plugin, which is where Neovim reads them from (queries/<language>/).
#
# The grammar repository is the one place the queries are edited; this keeps the
# plugin's copies identical to it.
#
# Usage: scripts/sync-queries.fish [--treesitter PATH]

set -l here (cd (dirname (status filename)); and pwd)
set -l root (realpath $here/..)
set -l treesitter (realpath $root/../tandem-treesitter)

for i in (seq (count $argv))
    switch $argv[$i]
        case --treesitter
            set treesitter (realpath $argv[(math $i + 1)])
    end
end
if set -q TANDEM_TREESITTER
    set treesitter (realpath $TANDEM_TREESITTER)
end

if not test -d $treesitter/queries
    echo "sync-queries: no $treesitter/queries" >&2
    exit 1
end

mkdir -p $root/queries/tandem
for name in highlights folds injections
    set -l source $treesitter/queries/$name.scm
    set -l destination $root/queries/tandem/$name.scm
    printf '; Copied verbatim from Unanimous-Inc/tandem-treesitter queries/%s.scm.\n; Edit it there and re-run scripts/sync-queries.fish; this copy is what Neovim loads.\n' $name >$destination
    cat $source >>$destination
    echo "synced $destination"
end
