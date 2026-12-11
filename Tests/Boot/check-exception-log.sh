#!/bin/sh
# Checks QEMU's exception log of a passing boot: the only exception the kernel may take is its
# power-off call.
#
# Usage: check-exception-log.sh <qemu.log>
#
# The log is the one `boot-test.sh` writes with `-d int,guest_errors`. It passes when it holds
# exactly one "Taking exception" line, that line names a hypervisor call, QEMU handled the call as
# PSCI, and no line reports a PL011 guest error, a data abort or an undefined instruction. Until
# the kernel has exception vectors, any other exception means it is lost.
#
# Prints one result line, "EXCEPTION LOG: clean" or "EXCEPTION LOG: <what is wrong>", and exits 0
# only when the log is clean.

set -u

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

# MARK: - Check

[ $# -eq 1 ] || { echo "usage: $0 <qemu.log>" >&2; exit 2; }
log="$1"

if [ ! -f "$log" ]; then
    echo "EXCEPTION LOG: no log at $log"
    exit 1
fi

fail() {
    echo "EXCEPTION LOG: $1"
    echo "--- $log"
    cat "$log"
    echo "---"
    exit 1
}

exception_count=$(grep -c "$EXCEPTION_LINE" "$log")
[ "$exception_count" -eq 1 ] || fail "expected exactly one exception, found $exception_count"

grep "$EXCEPTION_LINE" "$log" | grep -qF "$HYPERVISOR_CALL" || fail "the one exception is not a hypervisor call"
grep -qxF "$HANDLED_AS_PSCI" "$log" || fail "the hypervisor call was not handled as PSCI"

if grep -qE "$FORBIDDEN_PATTERN" "$log"; then
    fail "the log reports a fault or a PL011 guest error"
fi

echo "EXCEPTION LOG: clean"
