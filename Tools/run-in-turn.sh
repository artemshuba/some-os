#!/bin/sh
# Runs `make` in this tree on the Mac that test-remote.sh copied it to, after the runs that came before.
# Usage: run-in-turn.sh 'arguments of make'
set -eu

lock=$HOME/someos-runs/run.lock
export PATH="/opt/homebrew/bin:$PATH"

# No carriage returns in what goes back.
stty -opost 2> /dev/null || true

# test-breakages asks git for the files of the tree.
if [ ! -d .git ]; then
    git init --quiet
fi

if ! lockf -k -s -t 0 "$lock" true; then
    echo "waiting for the run before this one"
fi

exec lockf -k "$lock" sh -c "make $1"
