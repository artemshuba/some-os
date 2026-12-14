#!/bin/sh
# Lists the Makefile's targets for `make help`, each with the first sentence of its comment.
#
# Usage: make-help.sh <Makefile>
#
# A target's comment is the run of `# ` lines right above its rule, starting `# <target>: ` (or
# `# <target>, <target>: ` for several rules that share one comment, which is printed once, under
# all their names). A rule with no such comment is not listed, so the list shows what the Makefile
# documents: `docs/CODE_STYLE.md` asks every target for a description.

awk '
    # A comment line extends the block above the next rule; any other line but a rule ends it.
    /^# / {
        block = (block == "" ? "" : block " ") substr($0, 3)
        next
    }

    # A rule: a lower-case name, a colon, and not an assignment.
    /^[a-z][a-z0-9-]*:/ && !/^[a-z][a-z0-9-]*:=/ {
        name = substr($0, 1, index($0, ":") - 1)
        split(block, parts, ": ")
        names = parts[1]
        if (block != "" && (names == name || index(names ", ", name ", ") == 1)) {
            text = substr(block, length(names) + 3)
            end = index(text, ". ")
            if (end > 0) text = substr(text, 1, end)
            printf "  %-30s %s\n", names, text
        }
        block = ""
        next
    }

    { block = "" }
' "$1"
