#!/bin/sh
# After check-exception-log.sh has verified the exception sequence, compare the kernel's
# diagnosis with QEMU's first exception and the corresponding instruction in this build.
# Usage: check-fault.sh trap|fault log-directory kernel.elf llvm-nm llvm-symbolizer
set -eu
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

# Keep the fields as strings. FAR may be too large for awk to represent exactly.
field() {
    awk -v name="$1" '
        /^Taking exception/ && ++count > 1 { exit }
        count == 1 && $1 == "...with" && $2 == name {
            sub(/^.*\//, "", $3)
            if ($3 !~ /^0x[0-9a-fA-F]+$/ || length($3) > 18) exit 1
            print substr("0000000000000000", 1, 18 - length($3)) tolower(substr($3, 3))
            found = 1
            exit
        }
        END { if (!found) exit 1 }
    ' "$logs/qemu.log" || fail "missing or invalid $1 in first exception"
}

pc=$(field ELR)
syndrome=$(field ESR)
previous=''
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
        address=$(field FAR)
        [ "$address" = ffff000000000000 ] || fail "unexpected fault address 0x$address"
        load=$("$nm" "$elf" | awk '$3 == "arch_selftest_load" { print $1 }')
        [ "$pc" = "$load" ] || fail "0x$pc does not point to arch_selftest_load"
        previous='SwiftOS: about to read '
        reason="data abort reading: address 0x$address,"
        ;;
    *) fail "unknown test $kind" ;;
esac

expected="SwiftOS: PANIC: $reason pc 0x$pc, syndrome 0x$syndrome"
awk -v expected="$expected" -v previous="$previous" '
    /^SwiftOS: PANIC:/ { panics++ }
    /^SwiftOS: BOOT PASS/ { passed = 1 }
    $0 == expected && (previous == "" || last == previous) { matched = 1 }
    { last = $0 }
    END { exit !(matched && panics == 1 && !passed) }
' "$logs/serial.log" || fail "expected one panic at the deliberate fault site and no PASS: $expected"
echo "FAULT CHECK: $kind at 0x$pc matches the image and QEMU"
