#!/bin/sh
# Read the Swift display name without building a host tool. It also names the disk image.
set -eu
export LC_ALL=C
source_file="$(dirname "$0")/../Kernel/someOS/SystemIdentity.swift"
name=$(sed -n 's/^ *public static let name: StaticString = "\([A-Za-z][A-Za-z0-9]*\)"$/\1/p' "$source_file")
case "$name" in
    ''|*[!A-Za-z0-9]*) echo "Expected one ASCII system name in $source_file" >&2; exit 1 ;;
esac
printf '%s\n' "$name"
