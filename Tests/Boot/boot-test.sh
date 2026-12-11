#!/bin/sh
# Boots a kernel headless in QEMU under a timeout and says how the boot ended.
#
# Usage: boot-test.sh --expect pass|panic|hang --timeout <seconds> <kernel.elf> <output dir>
#
# The kernel's serial port goes to <output dir>/serial-raw.log, and the same text without carriage
# returns to <output dir>/serial.log. QEMU's log of exceptions and guest errors goes to
# <output dir>/qemu.log. The run is classified as one of:
#
#   hang        the timeout ended QEMU;
#   qemu-error  QEMU exited by itself with a non-zero status;
#   panic       QEMU exited by itself and a line starts with the panic prefix;
#   pass        QEMU exited by itself, a line is exactly the pass marker, and no line is a panic;
#   no-marker   QEMU exited by itself with neither.
#
# The script prints one result line, "BOOT TEST: <outcome> (expected <expected>) in <seconds>s",
# then the serial log, and exits 0 only when the outcome is the expected one. It signals no process
# but the QEMU it started, and leaves none running.
#
# QEMU and QEMU_MACHINE_FLAGS come from the environment; `make` exports its own values. The
# defaults below are the Makefile's, so the script also runs on its own.

set -u

# MARK: - Constants

# The exact line a kernel prints when its boot test passed.
PASS_MARKER='SwiftOS: BOOT PASS'

# The start of the line a kernel prints when it panics.
PANIC_PREFIX='SwiftOS: PANIC: '

# Seconds QEMU gets to exit after the timeout's TERM before it is killed.
KILL_GRACE_SECONDS=2

# The exit status of `timeout` when it ended the command: 124 after TERM, 137 (128 + KILL) when
# the command had to be killed (timeout(1) on macOS).
TIMEOUT_STATUS=124
KILLED_STATUS=137

# The timeout program, macOS's own.
TIMEOUT_PROGRAM=/usr/bin/timeout

QEMU="${QEMU:-qemu-system-aarch64}"
QEMU_MACHINE_FLAGS="${QEMU_MACHINE_FLAGS:--machine virt -accel tcg -cpu cortex-a72 -smp 1 -m 128M -display none -monitor none}"

# MARK: - Arguments

usage() {
    echo "usage: $0 --expect pass|panic|hang --timeout <seconds> <kernel.elf> <output dir>" >&2
    exit 2
}

expected=''
timeout_seconds=''

while [ $# -gt 0 ]; do
    case "$1" in
        --expect) [ $# -ge 2 ] || usage; expected="$2"; shift 2 ;;
        --timeout) [ $# -ge 2 ] || usage; timeout_seconds="$2"; shift 2 ;;
        --*) usage ;;
        *) break ;;
    esac
done

[ $# -eq 2 ] || usage
kernel="$1"
output_dir="$2"

case "$expected" in
    pass | panic | hang) ;;
    *) usage ;;
esac

case "$timeout_seconds" in
    '' | *[!0-9]*) usage ;;
esac

if [ ! -f "$kernel" ]; then
    echo "error: no kernel at $kernel" >&2
    exit 2
fi

# MARK: - Boot

# Start from empty logs, so nothing from an earlier run can decide this one.
mkdir -p "$output_dir"
raw_serial_log="$output_dir/serial-raw.log"
serial_log="$output_dir/serial.log"
qemu_log="$output_dir/qemu.log"
rm -f "$raw_serial_log" "$serial_log" "$qemu_log"

# Boot under the timeout. The machine flags are split into words on purpose.
started_at=$(date +%s)
# shellcheck disable=SC2086
"$TIMEOUT_PROGRAM" -k "$KILL_GRACE_SECONDS" "$timeout_seconds" \
    "$QEMU" $QEMU_MACHINE_FLAGS \
    -serial "file:$raw_serial_log" \
    -d int,guest_errors -D "$qemu_log" \
    -kernel "$kernel" < /dev/null
qemu_status=$?
elapsed_seconds=$(($(date +%s) - started_at))

# MARK: - Classification

# The kernel writes a carriage return before every line feed; the checks compare plain lines.
touch "$raw_serial_log"
tr -d '\r' < "$raw_serial_log" > "$serial_log"

if [ "$qemu_status" -eq "$TIMEOUT_STATUS" ] || [ "$qemu_status" -eq "$KILLED_STATUS" ]; then
    outcome=hang
elif [ "$qemu_status" -ne 0 ]; then
    outcome=qemu-error
elif grep -q "^$PANIC_PREFIX" "$serial_log"; then
    outcome=panic
elif grep -qx "$PASS_MARKER" "$serial_log"; then
    outcome=pass
else
    outcome=no-marker
fi

# MARK: - Report

echo "BOOT TEST: $outcome (expected $expected) in ${elapsed_seconds}s"
if [ "$outcome" = qemu-error ]; then
    echo "QEMU exited with status $qemu_status"
fi
echo "--- serial log ($serial_log)"
cat "$serial_log"
echo "---"

[ "$outcome" = "$expected" ]
