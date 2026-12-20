#!/bin/sh
# Proves at build time that no exception handler can allocate, touch a thread or a task: walks the
# kernel's call graph from the two routines the vector table branches to, `fault_entry` and
# `interrupt_entry`, and fails if it reaches `posix_memalign` or `free`, the heap's hooks; the
# scheduler, which is `arch_switch_context` and every function of `Scheduler`, `Event`,
# `KernelThread`, `RunQueue` and `WaitQueue`; the executor, which is every function of
# `KernelExecutor`, `KernelClock`, `DomainClock` and `TaskSleepers` and every task entry point of
# the concurrency runtime, `swift_task…`, `swift_job…`, `swift_continuation…`, `swift_asyncLet…`; or
# a function that calls through a register (`blr`), whose target the walk cannot know. Prints the
# chain of callers on a failure.
#
# A node is a function symbol (`F` in the symbol table); a label inside a function belongs to it.
# An edge is a direct branch from one function to another: b, bl, b.<cond>, cbz, cbnz, tbz, tbnz.
# `br` is allowed: the compiler's jump tables use it. An indirect tail call is the limit this
# leaves, and the heap's run-time check covers it.
#
# The hooks and the switch must be branched to somewhere in the image, or the walk could not reach
# them and would pass for the wrong reason: a hook folded into its callers, or a toolchain that
# calls other names. The scheduler's Swift functions are found by their demangled names, so any of
# them the compiler inlined is covered by the function it was inlined into, and every switch goes
# through `arch_switch_context`, which assembly defines and nothing inlines.
#
# Usage: exception-paths.sh kernel.elf llvm-objdump swift-demangle scratch-directory
set -eu
export LC_ALL=C

elf=$1
objdump=$2
demangle=$3
scratch=$4

ROOTS="fault_entry interrupt_entry"
HEAP_HOOKS="posix_memalign free"
SWITCH=arch_switch_context

# The scheduler's and the executor's types, as their demangled names start: a function whose
# demangled name holds one, a specialization or a closure of theirs included, is theirs. The
# runtime's task entry points are C++ and C names, matched as they are in the symbol table; the
# executor's hook, `swift_task_enqueueGlobalImpl`, is one of them.
SCHEDULER_TYPES='Core\.(Scheduler|Event|KernelThread|KernelExecutor|KernelClock|DomainClock)|Support\.(RunQueue|WaitQueue|TaskSleepers)'
RUNTIME_TASK_NAMES='^swift_(task|job|continuation|asyncLet)'

mkdir -p "$scratch"
"$objdump" -t "$elf" > "$scratch/symbols"
"$objdump" -d --no-show-raw-insn "$elf" > "$scratch/disassembly"

# The scheduler's and the executor's functions, by name, one per line.
awk '/ F \.text/ { print $NF }' "$scratch/symbols" > "$scratch/function-names"
"$demangle" < "$scratch/function-names" > "$scratch/demangled-names"
paste "$scratch/function-names" "$scratch/demangled-names" |
    awk -F '\t' -v pattern="$SCHEDULER_TYPES" -v runtime="$RUNTIME_TASK_NAMES" \
        '$2 ~ pattern || $1 ~ runtime { print $1 }' > "$scratch/scheduler-names"
[ -s "$scratch/scheduler-names" ] || {
    echo "EXCEPTION PATHS: the image has no function of the scheduler, so the check would pass for the wrong reason" >&2
    exit 1
}

# The symbol table first, then the disassembly; the walk runs at the end.
if ! awk -F '\t' -v roots="$ROOTS" -v forbidden="$HEAP_HOOKS $SWITCH" -v switch_name="$SWITCH" '
    FILENAME == ARGV[1] { scheduler_function[$1] = 1; next }

    FILENAME == ARGV[2] {
        if ($0 ~ / F \.text/) { name = $NF; sub(/^.* /, "", name); function_symbol[name] = 1 }
        next
    }

    # A symbol starts: a function becomes the current one; a label is recorded as part of it.
    /^[0-9a-f]+ <.*>:$/ {
        name = $0; sub(/^[0-9a-f]+ </, "", name); sub(/>:$/, "", name)
        if (name in function_symbol) current = name
        owner[name] = current
        next
    }

    /^ *[0-9a-f]+:/ && current != "" {
        mnemonic = $2
        if (mnemonic == "blr" && !(current in indirect)) indirect[current] = $0
        if (mnemonic ~ /^(b|bl|b\.[a-z]+|cbz|cbnz|tbz|tbnz)$/ && match($0, /<[^>]+>/)) {
            target = substr($0, RSTART + 1, RLENGTH - 2)
            sub(/\+0x[0-9a-f]+$/, "", target)
            edges++; edge_from[edges] = current; edge_to[edges] = target
        }
    }

    END {
        split(forbidden, forbidden_names, " ")
        for (i in forbidden_names) is_forbidden[forbidden_names[i]] = 1

        # Edges to labels are edges to the function that holds them; branches inside a function
        # are not edges.
        for (e = 1; e <= edges; e++) {
            to = (edge_to[e] in owner) ? owner[edge_to[e]] : edge_to[e]
            if (to == edge_from[e] || !(to in function_symbol)) continue
            key = edge_from[e] SUBSEP to
            if (key in seen_edge) continue
            seen_edge[key] = 1
            callee_count[edge_from[e]]++
            callee[edge_from[e], callee_count[edge_from[e]]] = to
            called[to] = 1
        }

        # Each hook must be a symbol that something branches to: a hook the compiler inlined into
        # its callers is not a node the walk can reach, so the check would pass for the wrong reason.
        for (i in forbidden_names) {
            if (!(forbidden_names[i] in called)) {
                print "EXCEPTION PATHS: nothing in the image branches to " forbidden_names[i] ", so the check would pass for the wrong reason"
                exit 1
            }
        }

        # Breadth first, so each chain printed is a shortest one.
        split(roots, root_names, " ")
        head = 1; tail = 0
        for (i in root_names) {
            if (!(root_names[i] in function_symbol)) {
                print "EXCEPTION PATHS: the image has no " root_names[i] " symbol"
                exit 1
            }
            queue[++tail] = root_names[i]; reached[root_names[i]] = 1
        }

        while (head <= tail) {
            node = queue[head++]
            for (c = 1; c <= callee_count[node]; c++) {
                next_node = callee[node, c]
                if (next_node in reached) continue
                reached[next_node] = 1; parent[next_node] = node; queue[++tail] = next_node
            }
        }

        failed = 0
        for (node in reached) {
            reason = ""
            if (node == switch_name || node in scheduler_function) reason = "reaches the scheduler or the executor"
            else if (node in is_forbidden) reason = "reaches the heap"
            else if (node in indirect) reason = "calls through a register:" indirect[node]
            if (reason == "") continue
            chain = node
            for (n = node; n in parent; n = parent[n]) chain = chain " <- " parent[n]
            print "EXCEPTION PATH " reason ": " chain
            failed = 1
        }

        if (failed) exit 1
        print "EXCEPTION PATHS: " tail " functions reached from " roots "; none reaches posix_memalign, free, the scheduler or the executor, none calls through a register"
    }
' "$scratch/scheduler-names" "$scratch/symbols" "$scratch/disassembly" > "$scratch/result"; then
    "$demangle" --simplified < "$scratch/result" >&2
    echo "EXCEPTION PATHS: failed" >&2
    exit 1
fi

cat "$scratch/result"
