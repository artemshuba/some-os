#!/bin/sh
# Check the generated bitmap in isolation, including edits that preserve timestamps.
set -eu

scratch=$(mktemp -d "${TMPDIR:-/tmp}/someos-bitmap.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
for path in Makefile mk Kernel System Libraries Protocols Domains Commands Runtime Tests/Guest Fonts Tools; do
    mkdir -p "$scratch/$(dirname "$path")"
    cp -R "$path" "$scratch/$path"
done
cd "$scratch"

bitmap=build/generated/ConsoleBitmap.swift
generator=Tools/console-font.py
make --no-print-directory "$bitmap"
cp "$bitmap" original.swift
printf 'with Path(sys.argv[1]).open("a") as out: out.write("\\n")\n' >> "$generator"
touch -r "$bitmap" "$generator"
make --no-print-directory "$bitmap"
if cmp -s original.swift "$bitmap"; then
    echo "BITMAP: reused glyphs after a same-timestamp generator edit"
    exit 1
fi

rm Fonts/Terminus/ter-u16n.bdf.gz
if make --no-print-directory "$bitmap" > missing.log 2>&1; then
    echo "BITMAP: reused glyphs with the source strike missing"
    exit 1
fi
grep -q 'ter-u16n.bdf.gz' missing.log
echo "BITMAP: generator changes and missing strikes detected"
