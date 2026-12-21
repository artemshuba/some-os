# Toolchain

The reference environment is macOS on Apple silicon. Run `make tools` to check paths
and versions without installing anything. For compatibility issues, see
[Known pitfalls](TRAPS.md#tools-and-references). Automated changes to installed software
require prior approval with the package name, source and download size.

## Build tools

| Tool | Tested version and configuration |
| --- | --- |
| Swift | swift.org 6.4.3 release toolchain in `~/Library/Developer/Toolchains/swift-6.4.3-RELEASE.xctoolchain` |
| Xcode | macOS SDK, `xcrun` and LLDB. The host test package targets macOS 26. |
| QEMU | Homebrew 11.1.4 with `qemu-system-aarch64`, EDK II, device tree tools (`dtc` and `fdtget`) and the user network of libslirp for `make test-tcp` |
| CMake | Homebrew 4.5.1 with the Makefile generator for picolibc |
| Python | Python 3 standard library for the build and test harnesses |

The Makefile invokes `swiftc`, `swift`, `swift-format`, `clang`, `ld.lld`, `llvm-nm`,
`llvm-objdump` and `llvm-objcopy` by absolute path in the release toolchain. Xcode's
Swift 6.4.2 lacks the bare-metal Embedded Swift standard library. LLDB connects
to the QEMU debug stub. Set `TOOLCHAIN` to override the release toolchain directory.
The direct build accepts `QEMU` and `CMAKE` overrides for the executables on `PATH`.

## Required source archives

Create `artifacts/downloads/` at the repository root and save both archives there
under the filenames below. The directory is ignored by Git and survives `make clean`.
The build checks the pinned SHA-256 digests and reports the source URL for a missing
archive. Keep both files available even after a successful build.

| Filename | Source | Size | Build script |
| --- | --- | --- | --- |
| `swift-6.4.3-RELEASE.tar.gz` | [Swift 6.4.3 release tag](https://codeload.github.com/swiftlang/swift/tar.gz/refs/tags/swift-6.4.3-RELEASE) | 37 MB | [build-concurrency.sh](../Tools/build-concurrency.sh) |
| `picolibc-1.8.12.tar.xz` | [picolibc 1.8.12 release](https://github.com/picolibc/picolibc/releases/download/1.8.12/picolibc-1.8.12.tar.xz) | 3.2 MB | [build-picolibc.sh](../Tools/build-picolibc.sh) |

The concurrency build sets `SWIFT_THREAD_LOCAL` to `thread_local` in a private copy
of Swift's `Threading` headers. It checks the original definition before applying the
change. The `-mtp=el1` option selects `TPIDR_EL1` for thread-local state.
The picolibc build uses the release toolchain's Clang and places the C library for
hardware-isolated programs in `build/picolibc/`. Neither Meson nor a separate LLD
installation is required.

## Hardware references

Local copies of specifications can be stored under `artifacts/reference/`. This
directory is ignored by Git. Searchable text copies can be generated with
`pdftotext -layout` in `artifacts/reference/text/`. Cite the revision and the relevant
section or table when using a specification.

- **Arm architecture** — Arm ARM (DDI 0487 M.d), GICv3/v4 (IHI 0069 H.b), GICv2
  (IHI 0048 B.b), PSCI (DEN 0022 F.b) and SMCCC 1.7 (DEN 0028).
- **Device tree** — Devicetree Specification v0.4 and Linux bindings for the GIC,
  architected timer and PSCI, under `artifacts/reference/devicetree/`.
- **Clock** — [PrimeCell Real Time Clock PL031](https://developer.arm.com/documentation/ddi0224/c),
  DDI 0224C (472 KB).
- **Virtual devices** — [Virtual I/O Device specification](https://docs.oasis-open.org/virtio/virtio/v1.3/virtio-v1.3.pdf),
  local revision 1.3 csd01 (1.3 MB), under `artifacts/reference/virtio/`.

## UEFI disk build

`Loader/Makefile` uses the pinned Swift toolchain's `lld-link`, Clang ARM64 COFF assembler and
LLVM ELF tools. The Embedded Swift target is still `aarch64-none-none-elf`. A linked
position-independent payload is placed in a PE32+ wrapper. `Tools/check-payload.py` checks
the extracted span, PE entry and relocation directory. The host image writer and VM harness
use Python 3's standard library. The post-shutdown tree check uses `fdtget` from the installed
device tree tools.

`Tools/run-uefi.py` defines the common test and interactive VM. The serial console is on
the terminal for `make run-uefi`. The optional `make run-keyboard` profile also uses
QEMU's Cocoa display backend and `-device virtio-keyboard-device` for input. Serial
output stays in the launching terminal. The window shows the guest terminal using
`virtio-gpu-device,xres=1280,yres=720` by default. Both launchers provide 256 MiB.
The direct desktop also starts at 1280×720 with 256 MiB. Its Swift AppKit
helper uses the installed macOS SDK and does not request Accessibility
access. See [Desktop](architecture/Graphics.md#desktop) for window fitting.
The build reads [Terminus data](../Fonts/Terminus/) locally using Python's standard
library. The EFI partition includes its copyright and license in `SOMEOS/OFL.TXT`.
Type `shutdown` to end the guest. Ctrl+C goes to the guest, where it stops the running program, and
does not end QEMU. The standalone raw disk
from `make image` needs the same AArch64 virt profile with GICv2, ACPI off, two Cortex-A72
cores, modern VirtIO MMIO and a PL011 serial terminal. Attach it as a block device.

The VM uses QEMU's `/opt/homebrew/share/qemu/edk2-aarch64-code.fd` and a private copy of
`edk2-arm-vars.fd` for every run. The tested firmware identifies itself as
`edk2-stable202408-prebuilt.qemu.org`. The table layouts follow
[UEFI 2.11](https://uefi.org/specs/UEFI/2.11/), especially chapters 4, 7, 9 and 13.
The corresponding EDK II declarations are in
[UefiSpec.h](https://github.com/tianocore/edk2/blob/master/MdePkg/Include/Uefi/UefiSpec.h),
[LoadedImage.h](https://github.com/tianocore/edk2/blob/master/MdePkg/Include/Protocol/LoadedImage.h)
and [SimpleFileSystem.h](https://github.com/tianocore/edk2/blob/master/MdePkg/Include/Protocol/SimpleFileSystem.h).
