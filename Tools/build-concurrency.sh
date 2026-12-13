#!/bin/bash
# Builds Swift's embedded concurrency runtime for the kernel's target, aarch64-none-none-elf, from
# the Swift 6.4.3 sources, with the toolchain's own swiftc and clang.
#
# Usage: build-concurrency.sh archive sources toolchain-bin sdk output
#   archive        the tag's source archive, swift-6.4.3-RELEASE.tar.gz from codeload.github.com
#   sources        where the parts of the archive the build reads are unpacked, once
#   toolchain-bin  the Swift 6.4.3 toolchain's bin directory
#   sdk            the macOS SDK, whose libc++ and C headers the C++ half compiles against
#   output         where the module and the archive go
#
# Writes, under output:
#   module/_Concurrency.swiftmodule/aarch64-none-none-elf.swiftmodule   the module, for -I
#   libswift_Concurrency.a                                              the runtime's C++ half
#
# The toolchain ships both for x86_64-unknown-none-elf and not for this target only because the
# stdlib's CMake filters target names for `arm64`, which `aarch64` does not contain
# (swiftlang/swift#89835); that CMake configures only inside a whole toolchain build. So this
# script does what its embedded branch does for one target, in
# stdlib/public/Concurrency/CMakeLists.txt, with the flags of stdlib/cmake/modules: the Swift half
# is only a module, since Embedded Swift compiles a library's code into its client
# (`-emit-empty-object-file`), and the C++ half is an archive of the files the branch lists.
set -euo pipefail

archive=$1
source_root=$2
toolchain_bin=$3
sdk=$4
output=$5

# The archive this script was written against; another version's files and flags differ.
readonly ARCHIVE_SHA256=bb81b230b21c408b5dd9aae46063961a129c7fbf1b68e844fef4f1871c96a5f2

# The archive's top directory, and the parts of it the build reads.
readonly TOP=swift-swift-6.4.3-RELEASE
readonly NEEDED_PATHS="$TOP/stdlib $TOP/include $TOP/utils/gyb.py $TOP/utils/availability-macros.def"

# The version CMake writes into swift/Runtime/CMakeConfig.h.
readonly VERSION_MAJOR=6
readonly VERSION_MINOR=4

readonly TARGET=aarch64-none-none-elf

# MARK: - Source

actual=$(/usr/bin/shasum -a 256 "$archive" | awk '{ print $1 }')
if [[ $actual != "$ARCHIVE_SHA256" ]]; then
    echo "CONCURRENCY: $archive is not the swift-6.4.3-RELEASE archive this script expects" >&2
    exit 1
fi

# Unpacked once; a stamp records a finished unpacking.
if [[ ! -f $source_root/unpacked.stamp ]]; then
    rm -rf "${source_root:?}/$TOP"
    mkdir -p "$source_root"
    # shellcheck disable=SC2086 # the paths are fixed words
    tar -xzf "$archive" -C "$source_root" $NEEDED_PATHS
    touch "$source_root/unpacked.stamp"
fi
src=$source_root/$TOP
concurrency=$src/stdlib/public/Concurrency

# Only what this script writes goes: the output directory also holds the build step's record of
# this run, which Tools/build-step.sh writes beside the library.
rm -rf "$output/generated" "$output/gyb" "$output/objects" "$output/module" "$output/swift-flags.rsp" \
    "$output/libswift_Concurrency.a"
mkdir -p "$output/generated/swift/Runtime" "$output/gyb" "$output/objects" \
    "$output/module/_Concurrency.swiftmodule"

# MARK: - Thread-local storage

# The runtime keeps three words per thread: the running task, the running job's executor record and
# the task-local fallback. Built with no threads, `Threading/Impl/Nothreads.h` makes them plain
# globals, which every kernel thread would share. A copy of the threading headers, found before the
# archive's (`-I $output/generated` comes first), declares them `thread_local` instead; with
# `-mtp=el1` below they are reached through TPIDR_EL1, which each kernel thread sets to its own block
# (Kernel/Arch/aarch64/Threads/context.S). The archive itself is left as it was unpacked.
readonly NO_THREADS_HEADER=swift/Threading/Impl/Nothreads.h
readonly PLAIN_THREAD_LOCAL='#define SWIFT_THREAD_LOCAL'
cp -R "$src/include/swift/Threading" "$output/generated/swift/Threading"
if [[ $(grep -cx "$PLAIN_THREAD_LOCAL" "$output/generated/$NO_THREADS_HEADER") != 1 ]]; then
    echo "CONCURRENCY: $NO_THREADS_HEADER no longer defines SWIFT_THREAD_LOCAL as this script expects" >&2
    exit 1
fi
sed "s/^$PLAIN_THREAD_LOCAL\$/$PLAIN_THREAD_LOCAL thread_local/" "$src/include/$NO_THREADS_HEADER" \
    > "$output/generated/$NO_THREADS_HEADER"

# MARK: - Generated sources

# The three gyb templates the CMakeLists lists, expanded by the archive's own gyb.
for template in Task+init TaskGroup+addTask Task+immediate; do
    python3 -I "$src/utils/gyb.py" --line-directive '' \
        -o "$output/gyb/$template.swift" "$concurrency/$template.swift.gyb"
done

# What configure_file makes of include/swift/Runtime/CMakeConfig.h.in.
sed -e "s/@SWIFT_VERSION_MAJOR@/$VERSION_MAJOR/" -e "s/@SWIFT_VERSION_MINOR@/$VERSION_MINOR/" \
    "$src/include/swift/Runtime/CMakeConfig.h.in" > "$output/generated/swift/Runtime/CMakeConfig.h"

# MARK: - The Swift half: the module

# Every availability macro, defined as `*`: under Embedded Swift every API is always available.
# Each SwiftStdlib macro has a StdlibDeploymentTarget twin.
swift_flags=$output/swift-flags.rsp
: > "$swift_flags"
grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$src/utils/availability-macros.def" |
    while IFS= read -r definition; do
        name=${definition%%:*}
        printf -- '-Xfrontend\n-define-availability\n-Xfrontend\n"%s:*"\n' "$name"
        if [[ $name == SwiftStdlib* ]]; then
            printf -- '-Xfrontend\n-define-availability\n-Xfrontend\n"%s:*"\n' \
                "${name/SwiftStdlib/StdlibDeploymentTarget}"
        fi
    done >> "$swift_flags"

# The Swift sources: the CMakeLists' common list, the embedded branch's one file, the gyb output.
swift_sources=()
while IFS= read -r file; do
    swift_sources+=("$concurrency/$file")
done < <(sed -n '/^set(SWIFT_RUNTIME_CONCURRENCY_SWIFT_SOURCES/,/^)/p' "$concurrency/CMakeLists.txt" |
    sed '1d;$d' | awk '{ print $1 }')
swift_sources+=("$concurrency/PlatformExecutorNone.swift" "$output"/gyb/*.swift)

# The embedded branch's flags, then what SwiftSource.cmake adds for a fragile stdlib module built
# optimized, then the CMakeLists' common Swift flags.
"$toolchain_bin/swiftc" \
    -target "$TARGET" \
    -enable-experimental-feature Embedded -parse-stdlib -DSWIFT_CONCURRENCY_EMBEDDED \
    -Xfrontend -emit-empty-object-file \
    -module-name _Concurrency -module-link-name swift_Concurrency \
    -parse-as-library -wmo -O -swift-version 5 \
    -no-link-objc-runtime \
    -Xfrontend -enforce-exclusivity=unchecked \
    -Xfrontend -disable-reflection-metadata \
    -Xfrontend -empty-abi-descriptor \
    -runtime-compatibility-version none \
    -disable-autolinking-runtime-compatibility-dynamic-replacements \
    -Xfrontend -disable-autolinking-runtime-compatibility-concurrency \
    -Xfrontend -disable-objc-interop \
    -enable-experimental-feature SuppressedAssociatedTypesWithDefaults \
    -enable-experimental-feature NonescapableTypes \
    -enable-experimental-feature LifetimeDependence \
    -enable-experimental-feature InoutLifetimeDependence \
    -enable-experimental-feature LifetimeDependenceMutableAccessors \
    -enable-experimental-feature Lifetimes \
    -enable-upcoming-feature MemberImportVisibility \
    -Werror StrictMemorySafety \
    -I "$concurrency/InternalShims" \
    -enable-experimental-feature IsolatedAny \
    -strict-memory-safety \
    -enable-experimental-feature AllowUnsafeAttribute \
    -enable-experimental-feature Extern \
    "@$swift_flags" \
    -emit-module -emit-module-path "$output/module/_Concurrency.swiftmodule/$TARGET.swiftmodule" \
    -c -o "$output/objects/empty.o" \
    "${swift_sources[@]}"
rm "$output/objects/empty.o"

# MARK: - The C++ half: the archive

c_sources=()
while IFS= read -r file; do
    c_sources+=("$concurrency/$file")
done < <(sed -n '/^set(SWIFT_RUNTIME_CONCURRENCY_C_SOURCES/,/^)/p' "$concurrency/CMakeLists.txt" |
    sed '1d;$d' | awk '{ print $1 }')

# The flags, by where they come from:
# - the target and the embedded branch's macOS-host flags for a non-Darwin target, with the
#   `arm64` define spelled for `aarch64`, and `__arm64__`, which clang defines only for Darwin
#   targets and the SDK's machine headers require of an ARM64 target;
# - the CMakeLists' common C flags, with the "none" global executor's;
# - the embedded branch's C flags;
# - _add_target_variant_c_compile_flags for an optimized embedded build with no threads;
# - the project's include directories, the patched threading headers first;
# - TPIDR_EL1 as the thread pointer, since the kernel runs at EL1 (see Thread-local storage).
# The C++ files add the dialect, libc++ and no RTTI or exceptions; the one C file needs none of it.
c_flags=(
    -target "$TARGET" -mtp=el1
    -isystem "$sdk/usr/include/c++/v1" -isystem "$sdk/usr/include" -D__APPLE__
    -DTARGET_CPU_ARM64=1 -D__arm64__=1
    -DSWIFT_TARGET_LIBRARY_NAME=swift_Concurrency
    -Dswift_Concurrency_EXPORTS -fswift-async-fp=never -D__STDC_WANT_LIB_EXT1__=1
    -DSWIFT_CONCURRENCY_ENABLE_DISPATCH=0
    -DSWIFT_CONCURRENCY_EMBEDDED=1 -DSWIFT_RUNTIME_EMBEDDED=1
    -ffunction-sections -fdata-sections -fno-exceptions -fno-unwind-tables
    -DSWIFT_RUNTIME '-DSWIFT_LIB_SUBDIR="embedded"' "-DSWIFT_ARCH=\"aarch64\"" -Os -DNDEBUG
    -DSWIFT_OBJC_INTEROP=0 -DSWIFT_LIBRARY_EVOLUTION=0 -DSWIFT_STDLIB_HAS_DLSYM=0
    -DSWIFT_STDLIB_HAS_DARWIN_LIBMALLOC=0 -DSWIFT_STDLIB_SINGLE_THREADED_CONCURRENCY
    -DSWIFT_THREADING_NONE
    -I "$output/generated" -I "$src/include" -I "$src/stdlib/include" -I "$src/stdlib/public"
    -I "$src/stdlib/public/SwiftShims"
    -I "$concurrency"
)

for source in "${c_sources[@]}"; do
    case "$source" in
        *.c) language=(-x c -std=c11) ;;
        *) language=(-x c++ -std=c++17 -stdlib=libc++ -fno-cxx-exceptions -fno-rtti) ;;
    esac
    "$toolchain_bin/clang" "${language[@]}" "${c_flags[@]}" -c "$source" \
        -o "$output/objects/$(basename "$source").o"
done

"$toolchain_bin/llvm-ar" rcs "$output/libswift_Concurrency.a" "$output"/objects/*.o
echo "CONCURRENCY: built $output/libswift_Concurrency.a and the module for $TARGET"
