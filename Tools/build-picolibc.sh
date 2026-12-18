#!/bin/bash
# Builds picolibc, the C library programs in boxes link, for aarch64-none-none-elf from its 1.8.12
# source archive, with the Swift toolchain's clang and picolibc's own CMake build.
#
# Usage: build-picolibc.sh archive sources toolchain-bin cmake output
#   archive        picolibc-1.8.12.tar.xz, from the GitHub releases of picolibc/picolibc
#   sources        where the archive is unpacked, once
#   toolchain-bin  the Swift 6.4.3 toolchain's bin directory
#   cmake          the CMake that configures the build
#   output         where the build and the library go
#
# Writes, under output:
#   libc.a            the library, libm's functions included
#   install/include   the library's headers, with picolibc.h as this configuration made it
#   headers.sha256    the headers' digests, paths from install/include, which the Makefile checks
#                     to rerun this script when one went missing or changed
#
# picolibc's CMake build is the one its sources describe besides meson; this script gives it a
# toolchain file for the target and the configuration below, and builds the library alone: no
# tests, no picocrt (a box's `_start` is Runtime/Picolibc/start.c) and no semihosting. The system
# functions picolibc calls are not in it either: Runtime/Picolibc/ provides them over the trap
# interface.
set -euo pipefail

archive=$1
source_root=$2
toolchain_bin=$3
cmake=$4
output=$5

# The archive this script was written against, as its release publishes it in
# picolibc-1.8.12.tar.xz.sha256sum; another version's options differ.
readonly ARCHIVE_SHA256=64e8c412e1c40fa6eb1a72d2b5cdbcbfe6ceca4cbea454edbad54557ffc747fa

# The archive's top directory.
readonly TOP=picolibc-1.8.12

readonly TARGET=aarch64-none-none-elf

# MARK: - Source

actual=$(/usr/bin/shasum -a 256 "$archive" | awk '{ print $1 }')
if [[ $actual != "$ARCHIVE_SHA256" ]]; then
    echo "PICOLIBC: $archive is not the picolibc 1.8.12 archive this script expects" >&2
    exit 1
fi

# Unpacked once; a stamp records a finished unpacking.
if [[ ! -f $source_root/unpacked.stamp ]]; then
    rm -rf "${source_root:?}/$TOP"
    mkdir -p "$source_root"
    tar -xJf "$archive" -C "$source_root"
    touch "$source_root/unpacked.stamp"
fi

# Only what this script writes goes: the output directory also holds the build step's record of
# this run, which Tools/build-step.sh writes beside the library.
rm -rf "$output/cmake" "$output/install" "$output/toolchain.cmake" "$output/libc.a" "$output/headers.sha256"
mkdir -p "$output"

# CMake reads the toolchain file and writes the build from its own directory: full paths.
output=$(cd "$output" && pwd)
source_root=$(cd "$source_root" && pwd)

# MARK: - Configuration

# The target and the compiler, for C and for the library's assembly (its string functions), which
# CMake would otherwise assemble for the host. Code that is neither position-independent nor
# stack-protected, as the programs themselves are compiled.
cat > "$output/toolchain.cmake" <<EOF
set(CMAKE_SYSTEM_NAME Generic)
set(CMAKE_SYSTEM_PROCESSOR aarch64)
set(CMAKE_C_COMPILER $toolchain_bin/clang)
set(CMAKE_C_COMPILER_TARGET $TARGET)
set(CMAKE_ASM_COMPILER $toolchain_bin/clang)
set(CMAKE_ASM_COMPILER_TARGET $TARGET)
set(CMAKE_AR $toolchain_bin/llvm-ar)
set(CMAKE_RANLIB $toolchain_bin/llvm-ranlib)
set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)
set(TARGET_COMPILE_OPTIONS -ffreestanding -fno-pic -fno-stack-protector)
EOF

# A box has one thread and no thread pointer: the library keeps errno and its other state in
# plain globals and takes no locks. Everything else is picolibc's default, printf's floating point
# included. Size over speed, as for a small library.
options=(
    -D__THREAD_LOCAL_STORAGE=OFF
    -D__SINGLE_THREAD=ON
    -DTESTS=OFF
    -DCMAKE_BUILD_TYPE=MinSizeRel
)

# MARK: - Build

# A make that runs this script passes its job server down; the nested build keeps to its own.
unset MAKEFLAGS MFLAGS MAKELEVEL

"$cmake" -G "Unix Makefiles" -S "$source_root/$TOP" -B "$output/cmake" \
    -DCMAKE_TOOLCHAIN_FILE="$output/toolchain.cmake" -DCMAKE_INSTALL_PREFIX="$output/install" \
    "${options[@]}" > "$output/configure.log"
"$cmake" --build "$output/cmake" --parallel "$(sysctl -n hw.ncpu)" > "$output/build.log"
"$cmake" --install "$output/cmake" > "$output/install.log"
mv "$output/install/lib/libc.a" "$output/libc.a"
(cd "$output/install/include" && find . -type f | LC_ALL=C sort | xargs /usr/bin/shasum -a 256) \
    > "$output/headers.sha256"
echo "PICOLIBC: built $output/libc.a for $TARGET"
