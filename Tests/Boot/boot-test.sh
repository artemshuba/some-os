#!/bin/sh
# Boots a kernel headless in QEMU under a timeout and says how the boot ended.
#
# Usage: boot-test.sh --expect pass|panic|hang --timeout <seconds> <kernel.elf> <output dir>
#
# The kernel's serial port goes to <output dir>/serial-raw.log, and the same text without carriage
# returns to <output dir>/serial.log. QEMU's log of exceptions and guest errors goes to
# <output dir>/qemu.log, and its own messages to <output dir>/qemu-stderr.log. The run is
# classified as one of:
#
#   hang        the timeout ended QEMU;
#   qemu-error  QEMU exited by itself with a non-zero status;
#   panic       QEMU exited by itself and a line starts with the panic prefix;
#   pass        QEMU exited by itself, a line is exactly the pass marker, and no line is a panic;
#   no-marker   QEMU exited by itself with neither.
#
# The script prints one result line, "BOOT TEST: <outcome> (expected <expected>) in <seconds>s",
# then the serial log, and exits 0 only when the outcome is the expected one. It signals no process
# but the QEMU it started, and leaves none running. Interrupted (Ctrl-C, TERM or HUP), it ends that
# QEMU and exits non-zero without classifying the run.
#
# The timeout must be at least one second: `timeout` reads zero as "no limit", and a test without a
# limit could hang forever.
#
# QEMU and QEMU_MACHINE_FLAGS come from the environment; `make` exports its own values. The
# defaults below are the Makefile's, so the script also runs on its own.

set -u

# MARK: - Constants

# The exact line a kernel prints when its boot test passed: `bootPassMarker` in
# Kernel/Core/Boot/KernelMain.swift. Part of the boot-test interface; change both together.
PASS_MARKER='SwiftOS: BOOT PASS'

# The start of the line a kernel prints when it panics: `panicPrefix` in
# Kernel/Core/Panic/Panic.swift. Part of the boot-test interface; change both together.
PANIC_PREFIX='SwiftOS: PANIC: '

# Seconds QEMU gets to exit after the timeout's TERM before it is killed.
KILL_GRACE_SECONDS=2

# The exit status of `timeout` when it ended the command: 124 after TERM, 137 (128 + KILL) when
# the command had to be killed (timeout(1) on macOS).
TIMEOUT_STATUS=124
KILLED_STATUS=137

# The exit status of an interrupted run: 128 plus SIGINT's number, as a shell reports Ctrl-C.
INTERRUPTED_STATUS=130

# The timeout program, macOS's own. Without --foreground it runs QEMU in a process group of its
# own, outside the terminal's, so a Ctrl-C reaches only this script, which then ends the timeout.
TIMEOUT_PROGRAM=/usr/bin/timeout

# The Makefile's QEMU_MACHINE_FLAGS, repeated for runs outside `make`; keep the two the same.
DEFAULT_MACHINE_FLAGS='-machine virt -accel tcg -cpu cortex-a72 -smp 1 -m 128M -display none -monitor none'

QEMU="${QEMU:-qemu-system-aarch64}"
QEMU_MACHINE_FLAGS="${QEMU_MACHINE_FLAGS:-$DEFAULT_MACHINE_FLAGS}"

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

if [ "$timeout_seconds" -eq 0 ]; then
    echo "error: --timeout must be at least 1 second; 0 would mean no limit" >&2
    exit 2
fi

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
qemu_stderr_log="$output_dir/qemu-stderr.log"
rm -f "$raw_serial_log" "$serial_log" "$qemu_log" "$qemu_stderr_log"

# Ends the run when the script itself is interrupted: the timeout passes the TERM on to QEMU, and
# kills it if it does not exit within the grace period. The run is not classified.
stop_on_interrupt() {
    trap - INT TERM HUP
    kill -TERM "$timeout_pid" 2> /dev/null
    wait "$timeout_pid" 2> /dev/null
    echo "BOOT TEST: interrupted (expected $expected); QEMU stopped, run not classified"
    exit "$INTERRUPTED_STATUS"
}

# Boot under the timeout, in the background so the script can still take a signal while it waits.
# QEMU's own messages, such as the note it prints when the timeout ends it, go to a file. The
# machine flags are split into words on purpose.
started_at=$(date +%s)
# shellcheck disable=SC2086
"$TIMEOUT_PROGRAM" -k "$KILL_GRACE_SECONDS" "$timeout_seconds" \
    "$QEMU" $QEMU_MACHINE_FLAGS \
    -serial "file:$raw_serial_log" \
    -d int,guest_errors -D "$qemu_log" \
    -kernel "$kernel" < /dev/null 2> "$qemu_stderr_log" &
timeout_pid=$!
trap stop_on_interrupt INT TERM HUP
wait "$timeout_pid"
qemu_status=$?
trap - INT TERM HUP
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
    echo "QEMU exited with status $qemu_status:"
    cat "$qemu_stderr_log"
fi
echo "--- serial log ($serial_log)"
cat "$serial_log"
echo "---"

[ "$outcome" = "$expected" ]
