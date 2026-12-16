#!/bin/sh
# Copies the tree as it is, uncommitted changes too, to another Mac and has `make` run there.
# Usage: test-remote.sh host 'arguments of make'
#
# What make prints comes back, and its exit code. Each tree has a folder of its own there, where its build stays from
# one run to the next. The runs of all trees wait for one another (run-in-turn.sh).
set -eu

host=$1
arguments=$2
tree=$(pwd -P)
folder=someos-runs/$(basename "$(dirname "$tree")")-$(printf '%s' "$tree" | shasum | cut -c 1-8)

# A second run of the same tree would change the sources under the first one.
if [ "${REMOTE_RUN_LOCKED:-}" != yes ]; then
    mkdir -p build
    export REMOTE_RUN_LOCKED=yes
    status=0
    lockf -k -s -t 0 build/remote-run.lock sh "$0" "$@" || status=$?

    # EX_TEMPFAIL: lockf did not get the lock.
    if [ "$status" = 75 ]; then
        echo "error: this tree is already being tested on $host" >&2
    fi

    exit "$status"
fi

remote() {
    ssh -o BatchMode=yes -o ConnectTimeout=15 -o ConnectionAttempts=3 -o ServerAliveInterval=30 "$@"
}

remote "$host" "mkdir -p $folder/artifacts/downloads" < /dev/null

# What is left out here is not deleted there.
rsync -a --delete --exclude=/.git --exclude=/.build --exclude=/build --exclude=/artifacts --exclude=.DS_Store \
    ./ "$host:$folder/"

if [ -d artifacts/downloads ]; then
    rsync -a artifacts/downloads/ "$host:$folder/artifacts/downloads/"
fi

# With a terminal there, the run ends when this end does, and leaves no virtual machine behind.
quoted=$(printf '%s' "$arguments" | sed "s/'/'\\\\''/g")
remote -tt "$host" "cd $folder && exec sh Tools/run-in-turn.sh '$quoted'" < /dev/null
