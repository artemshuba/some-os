# Toolchain

What builds, runs and debugs SwiftOS on the owner's Mac, and the documents facts are checked
against. Its traps are in `docs/TRAPS.md`, "Tools and references".

Checked on the owner's Mac on 2026-12-11. Both tools below were installed with the owner's
approval. Installing or upgrading anything else downloads software onto the owner's Mac: ask the
owner first, naming the package, its source and its size.

- **Swift 6.4.3, the swift.org release toolchain,** in
  `~/Library/Developer/Toolchains/swift-6.4.3-RELEASE.xctoolchain`. It builds the kernel, runs the
  host tests and formats the code. The Makefile calls its `swiftc`, `swift`, `swift-format`,
  `clang` and `ld.lld` by full path and never through `PATH`. `llvm-nm`, `llvm-objdump` and
  `llvm-objcopy` are in the same `usr/bin`, and are not on `PATH` either.
- **QEMU 11.1.4** from Homebrew, `/opt/homebrew/bin/qemu-system-aarch64`, found on `PATH`
  (`make QEMU=...` overrides it). `dtc` came with it.
- **Xcode's Swift is 6.4.2,** and it is what a bare `swift` runs. Its toolchain carries no
  Embedded Swift standard library for bare-metal targets, so it cannot build the kernel. Xcode's
  `lldb` is the debugger; it attaches to QEMU's debugger stub.
- **The Swift 6.4.3 source archive,** downloaded with the owner's approval on 2026-12-13:
  `artifacts/downloads/swift-6.4.3-RELEASE.tar.gz` (37 MB, from
  `codeload.github.com/swiftlang/swift/tar.gz/refs/tags/swift-6.4.3-RELEASE`, SHA-256 pinned in
  `Tools/build-concurrency.sh`; git-ignored, kept by `make clean`). Every kernel build needs it,
  even with the runtime already built in `build/concurrency/`: it is an input of the runtime's
  build step. Without it the build stops and names the URL. The script builds the runtime with
  its per-thread state as real thread-local variables: against a copy of its `Threading` headers
  where `SWIFT_THREAD_LOCAL` is `thread_local` (it stops if the original's definition changed),
  and with `-mtp=el1`, so they are found through `TPIDR_EL1`.
- **picolibc 1.8.12, the C library programs in boxes link,** downloaded with the owner's approval
  on 2026-12-13: `artifacts/downloads/picolibc-1.8.12.tar.xz` (3.2 MB, from
  `github.com/picolibc/picolibc/releases/download/1.8.12/`, SHA-256 as the release publishes it,
  pinned in `Tools/build-picolibc.sh`; git-ignored). Every kernel build needs it: the script runs
  picolibc's own CMake build with the toolchain's `clang` into `build/picolibc/`.
- **CMake 4.5.1** from Homebrew (`/opt/homebrew/bin/cmake`, found on `PATH`; `make CMAKE=...`
  overrides it), installed again with QEMU on 2026-12-14 after Homebrew's packages were lost. Only
  the picolibc step runs it, with its Makefile generator. `meson`, picolibc's other build, is not installed.
- Not installed and not needed: `swiftly`, a separate `lld`, `gdb`, `meson`.
- **Arm's documents,** downloaded by the owner, are in `artifacts/reference/` (git-ignored, never
  committed): the Arm ARM (DDI 0487 M.d), GICv3/v4 (IHI 0069 H.b), GICv2 (IHI 0048 B.b), PSCI
  (DEN 0022 F.b) and SMCCC 1.7 (DEN 0028). `artifacts/reference/text/` holds their text, made
  with `pdftotext -layout`, for searching. `artifacts/reference/devicetree/` holds the
  Devicetree Specification v0.4 (PDF and text) and the Linux bindings for the GIC, the
  architected timer and PSCI. Cite the document, its revision and the section or table.
- **Device documents,** downloaded with the owner's OK on 2026-12-14, in the same place and with
  their text in `artifacts/reference/text/`: Arm's PrimeCell Real Time Clock (PL031) Technical
  Reference Manual, DDI 0224C (472 KB, `documentation-service.arm.com`, linked from
  `developer.arm.com/documentation/ddi0224/c`), and the Virtual I/O Device (VIRTIO) specification,
  version 1.3, csd01 (1.3 MB, `docs.oasis-open.org/virtio/virtio/v1.3/virtio-v1.3.pdf`, in
  `artifacts/reference/virtio/`).

`make tools` prints the path and version of every tool in use.
