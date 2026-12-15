#!/bin/sh
# Reads the stores the library's tests wrote to disk images with the host's own decoder, and requires
# each to hold what its test says; then breaks copies of one, and requires the decoder to find it.
#
# Usage: check-store-images.sh <decoder> <directory>
set -eu

decoder=$1
directory=$2
found=$directory/found.txt
broken=$directory/broken.img
count=0

for image in "$directory"/*.img; do
    [ "$image" != "$broken" ] || continue
    expected=${image%.img}.txt
    place=$(head -n 1 "$expected")
    # Two words, the store's first block and its blocks.
    # shellcheck disable=SC2086
    python3 -I "$decoder" "$image" $place > "$found" || { tail -n 1 "$found"; exit 1; }

    if ! tail -n +2 "$expected" | diff - "$found" > "$directory/difference.txt" \
        && [ "$(grep -c '^[<>]' "$directory/difference.txt")" != 1 ]; then
        echo "store-images: $image does not hold what its test says: $directory/difference.txt" >&2
        exit 1
    fi

    tail -n 1 "$found"
    count=$((count + 1))
done

[ "$count" -ge 6 ] || { echo "store-images: only $count images were written" >&2; exit 1; }

# One bit of every block in use, in turn: each is of a superblock, a map or an object, of which the
# decoder must miss none, the lists of an object's pieces among them. Blocks nothing reaches may hold anything.
for name in commits pieces; do
python3 -I - "$decoder" "$directory/$name.img" "$broken" "$(head -n 1 "$directory/$name.txt")" <<'END'
import runpy
import shutil
import sys

decoder, image, broken, place = sys.argv[1:]
first, count = map(int, place.split())
reader = runpy.run_path(decoder)
BLOCK = reader["BLOCK"]

with open(image, "rb") as file:
    store = reader["Store"](file, first, count)
    store.walk()

# What a walk does not name: the superblocks, and the top map's versions that the two publications use.
blocks = sorted(store.owners) + [0, 1, 2, count - 1]
blocks += [block for one in (store.current, store.before)
           for block in store.geometry.map_blocks(0, 0, int.from_bytes(one.map[:8], "little") >> 49)]
shutil.copyfile(image, broken)

with open(broken, "r+b") as file:
    for block in blocks:
        offset = (first + block) * BLOCK + block * 37 % BLOCK
        file.seek(offset)
        byte = file.read(1)
        file.seek(offset)
        file.write(bytes([byte[0] ^ 0x10]))
        file.flush()

        try:
            reader["Store"](file, first, count).walk()
            sys.exit(f"store-images: the decoder reads block {block} with a wrong bit")
        except (reader["StoreError"], ValueError, KeyError):
            pass

        file.seek(offset)
        file.write(byte)
        file.flush()

print(f"store-images: a wrong bit in any of {len(blocks)} blocks is found")
END
done
rm -f "$broken" "$found" "$directory/difference.txt"
