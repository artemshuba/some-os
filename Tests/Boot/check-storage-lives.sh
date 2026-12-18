#!/bin/sh
# Check what the author learned from each next life of the storage domain, in the serial log of
# test-storage-faults: for each round, in order, where its first life faulted in the author's commit,
# and whether the author then found that commit done. A line apart from its round would not show a
# commit repeated where it must not be, or lost where it must not be.
#
# Where a life faults decides which root the disk holds (Domains/Services/Storage/StorageFault.swift): before
# its superblock is on its way, the old one; from then on, the new one, since the disk domain serves
# the queued superblock before anything the next life asks.
#
# Usage: check-storage-lives.sh <serial log>
set -eu

SYSTEM_NAME=$(sh "$(dirname "$0")/../../Tools/system-name.sh") || exit 1
export LC_ALL=C

awk -v system_name="$SYSTEM_NAME" '
    index($0, system_name ": domain author: found its commit not done ") == 1 { outcome = outcome "repeated " }
    index($0, system_name ": domain author: found its commit done ") == 1 { outcome = outcome "done " }
    index($0, system_name ": storage: its first life faulted ") == 1 {
        where = "elsewhere"
        if (/before its superblock/) where = "superblock"
        if (/before its first flush/) where = "flush"
        if (/with its superblock on its way/) where = "queued"
        if (/before its answer/) where = "answer"
        rounds = rounds (rounds == "" ? "" : ", ") where ": " outcome
        outcome = ""
    }
    END {
        expected = "superblock: repeated , flush: repeated , queued: done , answer: done "
        if (rounds != expected) {
            print "STORAGE LIVES: expected \"" expected "\", found \"" rounds "\""
            exit 1
        }
        print "STORAGE LIVES: the commit was repeated after a fault before its superblock, and only then"
    }
' "$1"
