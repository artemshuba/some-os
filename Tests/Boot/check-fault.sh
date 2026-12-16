#!/bin/sh
# After check-exception-log.sh has verified the exception sequence, compare the kernel's
# diagnosis with QEMU's last exception the kernel took at EL1 that is neither an IRQ nor its
# power-off call, and the corresponding instruction in this build.
# Usage: check-fault.sh trap|fault|fault-null|fault-write|fault-execute|fault-overflow|thread-overflow|
#        domain-kernel-trap|core-fault log-directory kernel.elf llvm-nm llvm-symbolizer [cores for thread-overflow]
set -eu

SYSTEM_NAME=$(sh "$(dirname "$0")/../../Tools/system-name.sh") || exit 1
export LC_ALL=C

kind=$1
logs=$2
elf=$3
nm=$4
symbolizer=$5

fail() {
    echo "FAULT CHECK: $*" >&2
    exit 1
}

# MemoryMap.threadStacks starts at 511 GiB. ThreadStackLayout puts the guard below each stack.
THREAD_STACK_BASE=0x7fc0000000
THREAD_SLOT_BYTES=0x8000
THREAD_GUARD_BYTES=0x4000

# The field $1 of the last exception the kernel took at EL1 that is neither an IRQ nor the power-off
# call, the fault that ended the boot: IRQs the timer raised come before it in the log when the fault
# happens after the timer started, and so do the exceptions boxes took at EL0 (their next line says
# "...from EL0 to EL1") and the faults of typed domains that the kernel contained. Keep the fields as
# strings. FAR may be too large for awk to represent exactly.
field() {
    awk -v name="$1" '
        /^Taking exception/ {
            candidate = index($0, "[IRQ]") == 0 && index($0, "[Hypervisor Call]") == 0
            first_line = 1
            fault = 0
            next
        }
        first_line {
            first_line = 0
            fault = candidate && $0 != "...from EL0 to EL1"
            if (fault) { value = ""; invalid = 0 }
        }
        fault && $1 == "...with" && $2 == name {
            sub(/^.*\//, "", $3)
            invalid = $3 !~ /^0x[0-9a-fA-F]+$/ || length($3) > 18
            value = substr("0000000000000000", 1, 18 - length($3)) tolower(substr($3, 3))
        }
        END {
            if (value == "" || invalid) exit 1
            print value
        }
    ' "$logs/qemu.log" || fail "missing or invalid $1 in the last fault"
}

# The core that took the last fault, as its "Taking exception" line names it ("on CPU n"): a thread
# runs on whichever core takes it, so a fault in thread context may be on any core.
fault_core() {
    awk '
        /^Taking exception/ {
            candidate = index($0, "[IRQ]") == 0 && index($0, "[Hypervisor Call]") == 0
            candidate_core = $NF
            first_line = 1
            next
        }
        first_line {
            first_line = 0
            if (candidate && $0 != "...from EL0 to EL1") core = candidate_core
        }
        END {
            if (core !~ /^[0-9]+$/) exit 1
            print core
        }
    ' "$logs/qemu.log" || fail "missing the core of the last fault"
}

# The address of a symbol of the image, as 16 lower-case hex digits.
symbol() {
    value=$("$nm" "$elf" | awk -v name="$1" '$3 == name { print $1 }')
    [ -n "$value" ] || fail "missing symbol $1"
    echo "$value"
}

# Fails unless the address 0x$1 lies in [0x$2, 0x$3). The addresses fit the shell's 64-bit numbers.
require_inside() {
    [ $((0x$1)) -ge $((0x$2)) ] && [ $((0x$1)) -lt $((0x$3)) ] || fail "0x$1 is not in 0x$2..<0x$3 ($4)"
}

# Fails unless the syndrome is exactly $1, the value the deliberate fault was observed to give.
require_syndrome() {
    [ "$syndrome" = "$1" ] || fail "expected syndrome 0x$1, found 0x$syndrome"
}

pc=$(field ELR)
syndrome=$(field ESR)
previous=''

core=$(fault_core)
case "$kind" in
    trap)
        [ "$syndrome" = 00000000f2000001 ] || fail "expected BRK #1"
        source=Kernel/Core/Boot/KernelMain.swift
        line=$(awk '/^[[:space:]]*preconditionFailure\("deliberate trap/ { print NR }' "$source")
        [ -n "$line" ] || fail "missing deliberate trap in $source"
        "$symbolizer" --obj="$elf" "0x$pc" | grep -qF "$source:$line:" ||
            fail "0x$pc does not point to $source:$line"
        reason='a run-time check failed:'
        ;;
    fault)
        # A read in the closed upper half: a translation fault at level 0.
        require_syndrome 0000000096000004
        address=$(field FAR)
        [ "$address" = ffff000000000000 ] || fail "unexpected fault address 0x$address"
        [ "$pc" = "$(symbol arch_selftest_load)" ] || fail "0x$pc does not point to arch_selftest_load"
        previous="${SYSTEM_NAME}: about to read "
        reason="read of unmapped memory: address 0x$address,"
        ;;
    fault-null)
        # A read at 0x10, where nothing is mapped: a translation fault at level 2.
        require_syndrome 0000000096000006
        address=$(field FAR)
        [ "$address" = 0000000000000010 ] || fail "unexpected fault address 0x$address"
        [ "$pc" = "$(symbol arch_selftest_load)" ] || fail "0x$pc does not point to arch_selftest_load"
        reason="read of unmapped memory: address 0x$address,"
        ;;
    fault-write)
        # A store to code: a permission fault at level 3, a write.
        require_syndrome 000000009600004f
        address=$(field FAR)
        [ "$address" = "$(symbol arch_selftest_store_target)" ] || fail "0x$address is not arch_selftest_store_target"
        require_inside "$address" "$(symbol __text_start)" "$(symbol __text_end)" "code"
        [ "$pc" = "$(symbol arch_selftest_store_access)" ] || fail "0x$pc does not point to arch_selftest_store_access"
        reason="write to read-only memory: address 0x$address,"
        ;;
    fault-execute)
        # A branch to data: a permission fault at level 3 on the fetch, at the branch's target.
        require_syndrome 000000008600000f
        address=$(field FAR)
        [ "$address" = "$(symbol arch_selftest_data_target)" ] || fail "0x$address is not arch_selftest_data_target"
        [ "$pc" = "$address" ] || fail "pc 0x$pc differs from the fault address 0x$address"
        require_inside "$address" "$(symbol __data_start)" "$(symbol __data_end)" "data"
        reason="execution of memory that is not code: address 0x$address,"
        ;;
    fault-overflow)
        # A push below the boot stack: a translation fault at level 3, a write, in the guard page.
        require_syndrome 0000000096000047
        address=$(field FAR)
        bottom=$(symbol __stack_bottom)
        guard=$(printf '%016x' $((0x$bottom - 0x1000)))
        require_inside "$address" "$guard" "$bottom" "the boot stack's guard page"
        [ "$pc" = "$(symbol arch_selftest_overflow_push)" ] || fail "0x$pc does not point to arch_selftest_overflow_push"
        reason="overflow of the boot stack: address 0x$address,"
        ;;
    thread-overflow)
        # The first free slot follows one idle thread per core and the executor's thread.
        cores=${6:?thread-overflow needs a core count}
        slot=$((cores + 1))
        start=$((THREAD_STACK_BASE + slot * THREAD_SLOT_BYTES))
        guard_start=$(printf '%016x' "$start")
        guard_end=$(printf '%016x' $((start + THREAD_GUARD_BYTES)))
        require_syndrome 0000000096000047
        address=$(field FAR)
        require_inside "$address" "$guard_start" "$guard_end" "slot $slot's guard"
        "$symbolizer" --obj="$elf" "0x$pc" | grep -qF descend || fail "0x$pc is not in the recursing function"
        reason="overflow of a thread's stack: address 0x$address, slot $slot,"
        ;;
    domain-kernel-trap)
        # A failed run-time check in kernel code a typed domain called: the kernel's own, so it
        # panics, though the domain's thread ran it.
        [ "$syndrome" = 00000000f2000001 ] || fail "expected BRK #1"
        source=Kernel/Core/Domains/DomainServices.swift
        line=$(awk '/^[[:space:]]*precondition\(.*deliberate trap/ { print NR }' "$source")
        [ -n "$line" ] || fail "missing deliberate trap in $source"
        "$symbolizer" --obj="$elf" "0x$pc" | grep -qF "$source:$line:" ||
            fail "0x$pc does not point to $source:$line"
        reason='a run-time check failed:'
        ;;
    core-fault)
        # The read of fault-null, on the second core, which reports it from its own fault stack.
        require_syndrome 0000000096000006
        address=$(field FAR)
        [ "$address" = 0000000000000010 ] || fail "unexpected fault address 0x$address"
        [ "$pc" = "$(symbol arch_selftest_load)" ] || fail "0x$pc does not point to arch_selftest_load"
        [ "$core" = 1 ] || fail "expected the fault on core 1, found it on core $core"
        reason="read of unmapped memory: address 0x$address,"
        ;;
    *) fail "unknown test $kind" ;;
esac

expected="${SYSTEM_NAME}: PANIC: $reason core $core, pc 0x$pc, syndrome 0x$syndrome"
awk -v system_name="$SYSTEM_NAME" -v expected="$expected" -v previous="$previous" '
    index($0, system_name ": PANIC:") == 1 { panics++ }
    index($0, system_name ": BOOT PASS") == 1 { passed = 1 }
    $0 == expected && (previous == "" || last == previous) { matched = 1 }
    { last = $0 }
    END { exit !(matched && panics == 1 && !passed) }
' "$logs/serial.log" || fail "expected one panic at the deliberate fault site and no PASS: $expected"
echo "FAULT CHECK: $kind at 0x$pc matches the image and QEMU"
