# Read First: SwiftOS Project Context

Read this before changing SwiftOS. It holds guardrails and stable invariants, not history — git is
the changelog. Last updated: 2026-12-11.

## How to use the documentation

- The owner's current instruction always wins. Docs are written by agents and can be stale: when
  they disagree with the owner or with the code, update the doc — never argue from it.
- Each decision lives in one file; link to it elsewhere instead of restating it. Don't record
  sprint narratives, test counts or line counts.
- Everything below marked **(default)** was proposed by Claude on 2026-12-11 and has not been
  confirmed by the owner. Treat it as the working assumption, and say so when a task depends on it.

| File | Owns |
|---|---|
| `READ_FIRST_PROJECT_CONTEXT.md` | Guardrails, toolchain, repository map, invariants, milestones |
| `docs/VISION.md` | The concept and the target architecture |
| `docs/CODE_STYLE.md` | How code is laid out, named, documented and tested |
| `docs/ARCHITECTURE.md` | The design of what is built, with a "where is X" table (from M0 on) |
| `CLAUDE.md` | How the agent team works |

## What the project is

- **A hobby operating system written for interest and fun** (owner, 2026-12-11). Nothing ships to
  users. A change is worth making when it teaches something or makes the system more interesting,
  not when it adds a checkbox.
- **Swift-first from the start** (owner, 2026-12-11): the kernel is Swift, and the system's own
  interfaces are designed for Swift instead of imitating POSIX and the C ABI.
- **The concept is in `docs/VISION.md`** (owner, 2026-12-11): the system's own software is isolated
  by Swift's type system in one address space, foreign code runs in hardware-isolated domains, and
  both live under one capability model; legacy software runs inside a POSIX personality; one kernel
  serves many products; the same system runs on a machine and hosted inside a Mac application. Read
  it before designing anything above the boot path.
- **The owner should come away knowing how it works.** Every landed change is handed over with a
  short explanation of the mechanism, not only a list of files **(default)**.

## Working choices

- **Language mode:** Embedded Swift (no runtime, no Foundation, no reflection) **(default)**.
- **Architecture:** aarch64 **(default)**. It is the host's own architecture, and QEMU's `virt`
  machine loads an ELF kernel directly with no bootloader.
- **Hardware:** QEMU only; no physical board until the kernel does something worth porting
  **(default)**.

## Toolchain

Checked on the owner's Mac on 2026-12-11:

- Xcode's Swift is 6.4.2 and its toolchain carries no Embedded Swift standard library for
  bare-metal targets, so the kernel cannot be built with it as is.
- Not installed: QEMU, `swiftly`, a swift.org toolchain, `ld.lld`, `llvm-objcopy`, `gdb`.
  Homebrew, `make` and `lldb` are present.
- Installing any of these downloads software onto the owner's Mac: ask the owner first, naming the
  package, its source and its size.

## Build, run and test

None of this exists yet; milestone M0 creates it. The contract M0 must provide, so that every
agent uses the same entry points **(default)**:

- `make build` — builds the kernel ELF.
- `make run` — boots it in QEMU with the serial port on the terminal.
- `make test` — runs host unit tests, then boots the kernel headless under a timeout and checks
  the serial log for the pass marker.
- `make debug` — boots QEMU halted, waiting for a debugger.
- `make host` — builds and starts the hosted Mac application (from the hosted track on).
- `make lint` — runs `swift-format lint --strict` with the repository's `.swift-format`, and the
  other mechanical checks `docs/CODE_STYLE.md` lists.

Once M0 lands, replace this section with the real commands and their traps.

## Repository map

Empty until M0 lands. The intended layering **(default)**:

- `Kernel/Arch/<arch>` — everything that knows the CPU: boot assembly, exception vectors, system
  registers, MMU, context switch, the linker script. `Kernel/Arch/host` is the hosted
  implementation of the same interface.
- `Kernel/Drivers` — device drivers; the only code that knows MMIO addresses and register layouts.
- `Host` — the macOS application the hosted system runs in, and the host drivers (file as disk,
  window as console and display, Metal). With `Kernel/Arch/host`, the only code that may import
  macOS modules.
- `Kernel/Core` — the portable kernel: memory management, scheduler, system calls.
- `Kernel/Support` — pure logic with no hardware in it (data structures, allocator algorithms,
  parsers), also built and tested on the host.
- `System` — services that run as typed domains above the kernel: storage, display, network.
- `Personalities` — the POSIX layer and the C library port.
- `Products` — composition roots: one per product, saying what starts with which capabilities.
- `Tests` — host unit tests and the in-QEMU boot tests.
- `artifacts/` — design specs, logs and build output; git-ignored.

## Stable invariants

Rules 1–10 are **(default)**: engineering rules for a kernel, proposed before any code existed.
Rules 11–15 follow from the concept the owner approved on 2026-12-11 (`docs/VISION.md`). Change
them here when the owner or the code says otherwise.

1. **Dependencies point down.** `Core` never reads a system register or an MMIO address; it calls
   `Arch` and `Drivers`. `Support` imports nothing from the kernel.
2. **Embedded Swift only.** Nothing that needs the Swift runtime, Foundation or reflection. The C
   symbols the compiler expects (`memcpy`, `memset`, the allocation hooks) are provided in one
   place, each with a comment saying who calls it.
3. **No heap before the heap.** Code that runs before the allocator is up uses no classes, arrays,
   strings that allocate or escaping closures. Early-boot code is marked as such.
4. **Interrupt context is bounded.** A handler never allocates, never blocks and takes no lock that
   thread context holds with interrupts enabled.
5. **Unsafe is fenced.** Raw pointers and volatile MMIO access live in small named types; the rest
   of the kernel uses their safe API. Every unsafe use says what makes it valid.
6. **One owner per resource.** Page frames, address spaces and handles are `~Copyable` where the
   language allows, so a resource cannot be duplicated or leaked by accident.
7. **Hardware facts are named and cited.** Addresses, register offsets, bit fields and magic values
   are named constants with a comment naming the source (the Arm ARM section, the device's
   datasheet, QEMU's device tree). Never a bare literal, never a value recalled from memory without
   checking the source.
8. **The memory map has one owner.** The linker script and one Swift file define where the kernel,
   its stacks and its mappings live; nothing else hard-codes an address.
9. **A hang is a failure.** Every QEMU run in a test has a timeout. Success is an explicit marker on
   the serial port; a missing marker fails the test. A kernel panic prints its reason and powers
   QEMU off, so a failing boot ends instead of hanging.
10. **Pure logic is tested on the host.** Anything in `Support` has unit tests that run on macOS
    with `swift test`, without QEMU.
11. **Hardware is discovered, not assumed.** A driver takes its base address and interrupt number
    from the device tree and is matched by its `compatible` string. Rule 7 still covers what the
    device tree does not carry (register offsets, bit fields). The only exception is the early
    console used before the device tree is parsed.
12. **No user interface and no product policy in the kernel.** Windows, input and the shell are
    ordinary domains; what a product starts is decided by its composition root, not by kernel code.
13. **Authority is a capability.** New interfaces take the right to do something as a value handed
    in by the caller. No global namespace, no "current user", no lookup by name that anyone may
    call.
14. **Unchecked code runs in a hardware domain.** C, C++ and any Swift that uses unsafe constructs
    outside the kernel's own fenced types never share the kernel's address space.
15. **One source above the bottom layer.** Everything above `Arch` and the drivers builds unchanged
    for bare metal and for the hosted application. It imports no macOS module and has no
    conditional compilation on the host system; the bare-metal build, where those modules do not
    exist, is what enforces this. The host layer stays thin: it adapts macOS to the bottom layer's
    interface and holds no system logic. A feature is done when it works on a machine, not only
    hosted.

## Milestones

The order is **(default)**; it follows what each step needs from the one before. M0–M3 are the same
for any kernel; the concept in `docs/VISION.md` starts to shape the work at M4.

- **M0 Boot:** toolchain, build, QEMU launch, a boot stub that reaches Swift, a line on the serial
  port, a headless boot test.
- **M1 Exceptions:** exception vectors, a readable panic, the device tree, the interrupt
  controller, a timer tick.
- **M2 Memory:** page-frame allocator, page tables and the MMU, a kernel heap (classes and
  collections work from here on).
- **M3 Threads:** kernel threads, context switch, a scheduler that serves as the executor for Swift
  concurrency, sleeping and waking.
- **M4 Hardware domains:** unprivileged code behind its own page tables, the trap interface, a
  program loader, a ported C library; a C program runs in its box.
- **M5 Typed domains:** Swift modules isolated by the type system, capabilities as values, typed
  channels, supervision and restart.
- **M6 Devices:** virtio block and storage, a framebuffer and a compositor.
- **M7 Personalities and products:** POSIX processes, then Linux binaries; a second product
  composed from the same tree.

**Hosted track** (owner, 2026-12-11; its timing is **(default)**): it starts after M3, when the
bottom layer's interface covers memory, time and threads. Its first step is the system up to the
scheduler running in a Mac application with a console window. From then on every milestone above
the bottom layer runs both on a machine and hosted.

## Change checklist

Add or update a test when touching the boot path, the memory map, page tables, the allocators, the
context switch, exception entry and return, or any `Support` logic. A change to anything the CPU
executes before Swift starts, or to the linker script, needs a headless boot run, not only a build.

Preserve unrelated working-tree changes. Keep build output and scratch files under `artifacts/` or
the system temp directory.

Code, comments, symbols, file names and commits are English. Conversation with the owner may be
Russian. `docs/CODE_STYLE.md` applies to all code here, with a section for assembly, linker scripts
and Makefiles.
