#!/bin/sh
# Checks the hosted seam (invariant 15): builds everything above `Arch` for macOS, against the stub
# `Arch` in `Kernel/Arch/host-stub`, which declares the machine's public interface and runs
# nothing. A name the modules above use that the stub lacks, or anything they import that macOS
# cannot give, fails the build here, before it piles up.
#
# Each module is built as the kernel builds it, Embedded Swift with the kernel's own flags and
# package boundaries, but for the host, with its triple and SDK and the toolchain's own embedded
# `_Concurrency` for macOS. Each becomes a module and an object; nothing is linked or run, as Core
# defines `malloc` and the runtime's hooks, which would stand in for the host's. This portability
# check shares one module directory. The kernel builds enforce the import allowlists.
#
# Usage: hosted-seam.sh swiftc sdk build-directory 'library...' 'protocol...' 'direct-sources' 'efi-sources' \
#            domain-folder...
#
# Compile Core once per composition, with the same source lists as the kernels.
# Each domain is the folder of its sources, as the build registers it (mk/modules.mk); the folder's
# last component is the domain's module name.
set -eu

swiftc=$1
sdk=$2
build=$3
libraries=$4
protocols=$5
core_sources=$6
efi_sources=$7
shift 7

# The host's triple: arm64 macOS 26, the first whose standard library has `InlineArray`, as the
# host tests' package says.
readonly HOST_TARGET=arm64-apple-macos26

# The kernel's flags (SWIFT_FLAGS in the Makefile) for the host's triple; `-ffreestanding` stays
# out, as the host's headers are the SDK's.
readonly FLAGS="-target $HOST_TARGET -sdk $sdk -enable-experimental-feature Embedded \
-enable-experimental-feature Volatile -wmo -parse-as-library -swift-version 6 -Osize \
-strict-memory-safety -Werror StrictMemorySafety -Xfrontend -disable-stack-protector"

# The package the kernel's modules share (KERNEL_PACKAGE_FLAGS in the Makefile).
readonly PACKAGE="-package-name someOSKernel"

modules=$build/modules
rm -rf "$build"
mkdir -p "$modules"

# build name search-paths source-directory [sources]: builds the module `name` from every Swift file
# under the directory, or from the sources when they are given, seeing only the modules its search
# paths name; prints the errors and fails if it does not build.
build() {
    name=$1
    paths=$2
    directory=$3
    sources=${4:-$(find "$directory" -name '*.swift' | sort)}
    log=$build/$name.log
    extra=""
    if [ "$name" = Terminal ] || [ "$name" = GraphicsDemo ] || [ "$name" = Compositor ]; then
        extra="$build/ConsoleBitmap.swift"
        python3 -I Tools/console-font.py "$extra"
    elif [ "$name" = StaticSite ]; then
        extra="$build/SiteContent.swift"
        python3 -I Tools/site-content.py "$extra"
    fi

    # Word splitting of the flags and paths is meant: each is a list of arguments.
    # shellcheck disable=SC2086
    if ! "$swiftc" $FLAGS $paths -module-name "$name" \
        -emit-module -emit-module-path "$modules/$name.swiftmodule" -c -o "$build/$name.o" \
        $sources $extra > "$log" 2>&1; then
        grep 'error:' "$log" >&2 || cat "$log" >&2
        echo "HOSTED SEAM: $name does not build for $HOST_TARGET against the stub Arch" >&2
        exit 1
    fi
}

build Support "" Kernel/Support
build Platform "-I $modules" Kernel/Platforms/QEMUVirt
build Arch "-I $modules" Kernel/Arch/host-stub
build Drivers "-I $modules" Kernel/Drivers
build someOS "$PACKAGE" Kernel/someOS

for library in $libraries; do
    build "$library" "" "Libraries/$library"
done

for protocol in $protocols; do
    build "$protocol" "$PACKAGE -I $modules" "Protocols/$protocol"
done

for folder in "$@"; do
    build "${folder##*/}" "-I $modules" "$folder"
done

build Core "$PACKAGE -I $modules" Kernel/Core "$core_sources"
build Core "$PACKAGE -I $modules -DEFI_KERNEL" Kernel/Core "$efi_sources"
echo "HOSTED SEAM: Support, Platform, Drivers, someOS, the libraries, the protocols, $# domains and both Core profiles build for $HOST_TARGET against the stub Arch"
