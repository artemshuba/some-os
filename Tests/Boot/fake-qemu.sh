#!/bin/sh
# Stands in for qemu-system-aarch64 in the boot test's self-test, `harness-self-test.sh`: writes
# chosen bytes as the serial output and as QEMU's exception log, then exits or hangs as told.
#
# Usage: QEMU=Tests/Boot/fake-qemu.sh sh Tests/Boot/boot-test.sh ...
#
# Reads from the environment:
#
#   FAKE_QEMU_SERIAL  a printf format for the serial output; octal escapes such as \377 give any
#                     byte, and \r\n ends a line the way the kernel does;
#   FAKE_QEMU_LOG     a printf format for the exception log; empty when unset;
#   FAKE_QEMU_END     `exit <status>` to exit with that status, or `hang` to wait until the boot
#                     test's timeout ends it.
#
# Of the arguments boot-test.sh gives QEMU it reads only `-serial file:<path>` and `-D <path>`. It
# writes all of them to standard error as one line, "fake-qemu: arguments |<first>|<second>|...|",
# so a test can see which words QEMU was given and in which order.

set -u

# MARK: - Constants

# The longest a `hang` waits, so a fake QEMU whose timeout went wrong still ends.
HANG_LIMIT_SECONDS=60

# MARK: - Arguments

serial_path=''
log_path=''

# Every argument between bars, before the loop below consumes them.
arguments='|'
for argument in "$@"; do
    arguments="$arguments$argument|"
done
echo "fake-qemu: arguments $arguments" >&2

while [ $# -gt 0 ]; do
    case "$1" in
        -serial) [ $# -ge 2 ] || exit 2; serial_path="${2#file:}"; shift 2 ;;
        -D) [ $# -ge 2 ] || exit 2; log_path="$2"; shift 2 ;;
        *) shift ;;
    esac
done

if [ -z "$serial_path" ] || [ -z "$log_path" ]; then
    echo "fake-qemu: needs -serial file:<path> and -D <path>" >&2
    exit 2
fi

# MARK: - Output

# The formats are the test's own, printed as formats on purpose so that escapes become bytes.
# shellcheck disable=SC2059
printf "${FAKE_QEMU_SERIAL:-}" > "$serial_path"
# shellcheck disable=SC2059
printf "${FAKE_QEMU_LOG:-}" > "$log_path"

# MARK: - End

case "${FAKE_QEMU_END:-exit 0}" in
    hang) exec sleep "$HANG_LIMIT_SECONDS" ;;
    'exit '*) exit "${FAKE_QEMU_END#exit }" ;;
    *) echo "fake-qemu: FAKE_QEMU_END must be 'exit <status>' or 'hang'" >&2; exit 2 ;;
esac
