#!/bin/sh
# Checks QEMU's exception log of a boot test: which exceptions the kernel took.
#
# Usage: check-exception-log.sh --expect power-off|none <qemu.log>
#
# The log is the one `boot-test.sh` writes with `-d int,guest_errors`. What it must hold:
#
#   power-off  exactly one "Taking exception" line, naming a hypervisor call that QEMU handled as
#              PSCI: the power-off call of a kernel that passed or panicked;
#   none       an empty log, so no "Taking exception" line and no guest error at all: a kernel that
#              halted on purpose, and did not hang because it faulted.
#
# With power-off, no line may report a PL011 guest error, a data abort or an undefined instruction.
# Until the kernel has exception vectors, any other exception means it is lost.
#
# Prints one result line, "EXCEPTION LOG: clean" or "EXCEPTION LOG: <what is wrong>", and exits 0
# only when the log is clean.

set -u

# The log is read as bytes, whatever the caller's locale.
LC_ALL=C
export LC_ALL

# MARK: - Constants

# The line QEMU writes for every exception the CPU takes (QEMU 11.1.4 target/arm/helper.c,
# arm_log_exception).
EXCEPTION_LINE='^Taking exception'

# The name QEMU gives an HVC exception (QEMU 11.1.4 target/arm/helper.c, arm_log_exception,
# excnames[EXCP_HVC]).
HYPERVISOR_CALL='[Hypervisor Call]'

# What QEMU adds when it serves the call as PSCI instead of passing it to EL2
# (QEMU 11.1.4 target/arm/helper.c, arm_cpu_do_interrupt).
HANDLED_AS_PSCI='...handled as PSCI call'

# Words that mark a fault or a misused device: a PL011 guest error, a data abort, an undefined
# instruction.
FORBIDDEN_PATTERN='PL011|Data Abort|Undefined Instruction'

# How many lines of a failing log are printed. A kernel that faults with no vectors takes the same
# exception over and over until the timeout, and its log can run to millions of lines.
SHOWN_LOG_LINES=40

# MARK: - Check

usage() {
    echo "usage: $0 --expect power-off|none <qemu.log>" >&2
    exit 2
}

[ $# -eq 3 ] && [ "$1" = --expect ] || usage
expected="$2"
log="$3"

case "$expected" in
    power-off | none) ;;
    *) usage ;;
esac

if [ ! -f "$log" ]; then
    echo "EXCEPTION LOG: no log at $log"
    exit 1
fi

fail() {
    echo "EXCEPTION LOG: $1"
    echo "--- $log (first $SHOWN_LOG_LINES lines)"
    head -n "$SHOWN_LOG_LINES" "$log"
    echo "---"
    exit 1
}

exception_count=$(grep -c "$EXCEPTION_LINE" "$log")

if [ "$expected" = none ]; then
    [ "$exception_count" -eq 0 ] || fail "expected no exception, found $exception_count"
    [ ! -s "$log" ] || fail "expected an empty log"
else
    [ "$exception_count" -eq 1 ] || fail "expected exactly one exception, found $exception_count"
    grep "$EXCEPTION_LINE" "$log" | grep -qF "$HYPERVISOR_CALL" || fail "the one exception is not a hypervisor call"
    grep -qxF "$HANDLED_AS_PSCI" "$log" || fail "the hypervisor call was not handled as PSCI"
fi

if grep -qE "$FORBIDDEN_PATTERN" "$log"; then
    fail "the log reports a fault or a PL011 guest error"
fi

echo "EXCEPTION LOG: clean"
