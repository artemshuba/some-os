#!/bin/bash
# Runs one compiler or linker command if its arguments or inputs have changed since it succeeded.
# Usage: build-step.sh output force|auto [input ...] -- tool [argument ...]
#
# GNU make 3.81 compares timestamps at one-second resolution. Even a changed list of sources
# can look as old as the object it should invalidate. Check the bytes instead, on every visit.
set -eu

output=$1
mode=$2
shift 2
inputs=("$0")
while [[ $1 != -- ]]; do
    inputs+=("$1")
    # Propagate a dependency's changed build settings even if its output bytes stayed the same. An
    # input another step wrote has that step's record; one written beside another output, as the
    # concurrency runtime's module is beside its library, has none and is checked by its bytes.
    case "$1" in
        *.o|*.a|*.swiftmodule)
            if [[ -f $1.inputs ]]; then
                inputs+=("$1.inputs")
            fi
            ;;
    esac
    shift
done
shift

mkdir -p "$(dirname "$output")"
record="$output.inputs"
pending=$(mktemp "$record.XXXXXX")
trap 'rm -f "$pending" "$pending.saved"' EXIT
printf '%s\0' "$@" > "$pending"
/usr/bin/shasum -a 256 "${inputs[@]}" >> "$pending"

if [[ $mode == auto && -f $output ]] && [[ -f $record ]] && tail -n +2 "$record" | cmp -s - "$pending"; then
    exit 0
fi

# A failed or interrupted compiler may leave a partial output. Never reuse it.
rm -f "$record"
printf '%s\n' "$*"
"$@"
# Give each successful build a generation. Rebuilding after a failure must also rerun
# dependent steps, even if the restored file and command match their last good versions.
{ printf '%s\n' "$pending"; cat "$pending"; } > "$pending.saved"
mv "$pending.saved" "$record"
