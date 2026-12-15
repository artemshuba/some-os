#!/bin/sh
# The domain rules: what a typed domain's sources may not contain beyond what the compiler refuses.
#
# Usage: check-domain.sh [--imports '<module>...'] <swiftc> <source>... [-- <command>...]
#
# Checks each source and prints every breach as `<source>:<line>: error: <reason>`. When there is
# none and a command follows `--`, runs it in this process's place, so a build step can check and
# compile at once; otherwise exits 0, or 1 after a breach.
#
# The compiler refuses the rest: a domain is built with strict memory safety as an error and in the
# Swift 6 mode, which refuse unmarked unsafe code and mutable global state, and without the
# kernel's package name, against a search path holding only SwiftOS and the concurrency runtime.
# These rules close what those leave open:
#
# - the word `unsafe`, in any form: an `unsafe` expression, the `@unsafe` attribute, and the
#   `unsafe` argument of `nonisolated`, `unowned` and `for`. Strict memory safety allows each when it is written, so a
#   domain may not write it. The rule reads the text: every line but those that are all comment,
#   which hold no code, so a comment after code counts too;
# - any attribute but the few in SAFE_ATTRIBUTES. The others are the escape hatches (`@unchecked`,
#   `@preconcurrency`, `@safe`, `@c` and the underscored ones, which name symbols by hand), or global
#   actors, whose state would outlive the domain that made it;
# - an import other than a plain `import SwiftOS`, or of a module `--imports` names (the protocols
#   and the libraries, for a domain; the concurrency runtime, for a library, which is checked by the
#   same rules and cannot see SwiftOS): of another module, of a submodule or a single declaration, or re-exported. The
#   rule reads the parse tree, so an import is found wherever the text puts it, after other code on
#   its line included;
# - a global or static constant whose value is not a literal. Its value would be made once, in
#   whichever domain touched it first, from that domain's heap, and then be every domain's: the
#   compiler allows it, the domains' isolation does not. The rule reads the parse tree.
#
# The rules on the parse tree read `swiftc -frontend -dump-parse`.

set -u

# The attributes a domain may write: none gives a right or lifts a check.
SAFE_ATTRIBUTES='discardableResult inlinable inline frozen Sendable escaping autoclosure available'

# The initializers a global or static constant may have, as the parse tree names them.
LITERAL_KINDS='integer_literal_expr float_literal_expr boolean_literal_expr string_literal_expr'

# The modules a source may import besides SwiftOS.
imports=''
if [ "${1:-}" = --imports ]; then
    imports="$2"
    shift 2
fi

swiftc="$1"
shift

sources=''
while [ $# -gt 0 ] && [ "$1" != -- ]; do
    sources="$sources $1"
    shift
done

if [ $# -gt 0 ]; then
    shift
fi

breaches=0

# The parse tree and the breaches of the source being checked, apart from the sources.
scratch=$(mktemp -d) || exit 1
trap 'rm -rf "$scratch"' EXIT
tree="$scratch/tree"
found="$scratch/breaches"

for source in $sources; do
    # Rules on the text: the word and the attributes.
    awk -v source="$source" -v safe="$SAFE_ATTRIBUTES" '
        BEGIN {
            split(safe, names, " ")
            for (i in names) allowed[names[i]] = 1
        }
        # A line that is all comment holds no code, wherever it is: in a string it is the string.
        /^[[:space:]]*\/\// { next }
        {
            line = $0
            if (line ~ /(^|[^A-Za-z0-9_])unsafe([^A-Za-z0-9_]|$)/) {
                printf "%s:%d: error: unsafe code is not allowed in a typed domain\n", source, NR
            }
            rest = line
            while (match(rest, /@[A-Za-z_][A-Za-z0-9_]*/)) {
                name = substr(rest, RSTART + 1, RLENGTH - 1)
                if (!(name in allowed)) {
                    printf "%s:%d: error: the attribute @%s is not allowed in a typed domain\n", source, NR, name
                }
                rest = substr(rest, RSTART + RLENGTH)
            }
        }
    ' "$source" > "$found" 2>&1

    # The rules on the parse tree: imports, and global and static constants.
    if ! "$swiftc" -frontend -dump-parse "$source" > "$tree" 2>&1; then
        cat "$tree"
        echo "$source:1: error: the domain rules could not parse this source"
        breaches=$((breaches + 1))
    fi

    awk -v source="$source" -v literals="$LITERAL_KINDS" -v imports="SwiftOS $imports" '
        BEGIN {
            split(literals, kinds, " ")
            for (i in kinds) literal[kinds[i]] = 1
            split(imports, modules, " ")
            for (i in modules) importable[modules[i]] = 1
        }
        # An import: after its range, a plain one names one module it may import and nothing else.
        /\(import_decl / {
            where = $0
            sub(/.*range=\[[^:]*:/, "", where)
            sub(/:.*/, "", where)
            rest = $0
            sub(/.*range=\[[^]]*\] /, "", rest)
            module = rest
            sub(/^module="/, "", module)
            sub(/"\)+$/, "", module)
            if (rest !~ /^module="[A-Za-z_][A-Za-z0-9_]*"\)+$/ || !(module in importable)) {
                printf "%s:%d: error: a typed domain imports SwiftOS, the protocols and the libraries, and nothing else\n", \
                    source, where
            }
        }
        /\(pattern_binding_decl / { constant = 1 }
        /original_init=/ {
            kind = $0
            sub(/.*original_init=/, "", kind)
            sub(/[ )].*/, "", kind)
            if (!(kind in literal)) constant = 0
        }
        /\(var_decl / && / let / && (/ static/ || / top_level_global/) && !constant {
            where = $0
            sub(/.*range=\[[^:]*:/, "", where)
            sub(/:.*/, "", where)
            name = $0
            sub(/^[^"]*"/, "", name)
            sub(/".*/, "", name)
            printf "%s:%d: error: the global or static constant %s must have a literal value in a typed domain\n", \
                source, where, name
        }
    ' "$tree" >> "$found"

    if [ -s "$found" ]; then
        cat "$found"
        breaches=$((breaches + $(wc -l < "$found")))
    fi
done

if [ "$breaches" -gt 0 ]; then
    exit 1
fi

if [ $# -gt 0 ]; then
    exec "$@"
fi
