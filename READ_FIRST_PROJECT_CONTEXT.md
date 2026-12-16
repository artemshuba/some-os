# someOS project guide

Read this guide before changing someOS. Start with the [README](README.md) to run
the system. Use this page to find the relevant interfaces, invariants and test targets.

## Documentation map

- The current request takes precedence over stale documentation. Update any document that
  conflicts with an explicit instruction or the implementation.
- Keep each decision in one place and link to it elsewhere. Git records project history.
- **(default)** marks a working assumption pending maintainer confirmation. Identify any
  assumption the current task depends on.

| Guide | Purpose |
| --- | --- |
| [Project guide](READ_FIRST_PROJECT_CONTEXT.md) | Commands, layers, invariant summaries and milestones |
| [Agent instructions](AGENTS.md) | Workflow, review and handover for coding agents. [Claude Code](CLAUDE.md) imports these rules. |
| [Vision](docs/VISION.md) | Design objectives and target architecture |
| [Architecture](docs/ARCHITECTURE.md) | Current implementation and source map |
| [Invariants](docs/INVARIANTS.md) | Constraints every change must preserve |
| [Testing](docs/TESTING.md) | Test targets, expected results and failure modes |
| [Known pitfalls](docs/TRAPS.md) | Toolchain, debugging, memory, threading and testing issues |
| [Toolchain](docs/TOOLCHAIN.md) | Required tools, source archives and hardware references |
| [Code style](docs/CODE_STYLE.md) | Formatting, naming, documentation and tests |
| [Hosted execution](docs/HOSTED_SEAM.md) | Machine interfaces and their equivalents on macOS |

## Project scope

someOS is an experimental operating system for AArch64. Its kernel and native APIs use
Swift's ownership and concurrency features. The design prioritizes mechanisms that can
be studied, tested in QEMU and explained from the hardware up.

Native services share an address space and use Swift's type system for isolation.
Hardware-isolated domains run foreign code. Both use capabilities to control access to
resources. The [target architecture](docs/VISION.md) also covers POSIX compatibility,
multiple products and hosted execution inside a macOS application. Read it before
designing subsystems above the boot path.

Include a short explanation of the mechanism with each completed change **(default)**.

## Working choices

- **Language** — Embedded Swift with a freestanding runtime, without Foundation or
  reflection **(default)**.
- **Architecture** — AArch64 **(default)**. QEMU's `virt` machine supports direct ELF boot.
- **Hardware** — QEMU is the current test platform. Physical boards are out of scope
  **(default)**.

## Toolchain

The build uses Swift 6.4.3 from swift.org and QEMU 11.1.4. Run `make tools` to
check the selected binaries. See [Toolchain](docs/TOOLCHAIN.md) for paths, required
archives and reference material, and [Known pitfalls](docs/TRAPS.md) for limitations.
Agents must request approval before installing or upgrading software and specify
the package, source and size.

## Build, run and test

Run Make targets from the repository root. The standard interface includes `build`,
`run`, `test`, `debug`, `lint` and `host` **(default)**. Run `make help` to list targets.

| Command | What it does |
|---|---|
| `make image` | Creates `build/uefi/someOS.img` with the EFI loader and persistent kernel. Refuses an existing file. |
| `make run-uefi` | Boots a fresh disposable disk through AArch64 EDK II to the serial prompt. Type `help`, `version` or `shutdown`. |
| `make run-keyboard` | Captures keys in the QEMU window via VirtIO. The prompt, echo and responses appear in the launching terminal. |
| `make test-keyboard` | Exercises keyboard-only input, both input device orders, the serial fallback and switching sources while editing a line. |
| `make efi-kernel` | Builds `build/efi-kernel/kernel.elf` with the handoff contract and the persistent boot path. |
| `make test-uefi-kernel` | Tests the real kernel on disposable writable disks, checking EFI memory ownership, both timers, serial and keyboard interaction, and disk preservation. |
| `make test-uefi` | Runs the loader's Swift tests, disk checks and firmware boots, including refusals. Separate from the direct kernel suite. |
| `make test-uefi-direct` | Builds the direct-boot kernel and verifies its refusal by the EFI loader on a temporary disk. |
| `make build` | Builds `build/kernel.elf`: the kernel's Swift modules, one per typed domain, and the assembly of `Arch` and the program bundle. |
| `make run` | Boots the kernel in QEMU with the serial port on the terminal, its disk the image the last run left in `build/disk.img`, so the store lives from run to run; `DISK_SIZE=64G` says how large a new one is, 1 GiB otherwise, in a sparse file; it powers off at the end, so the command returns. |
| `make run-fresh` | As `make run`, with a new disk, which later runs then keep. What was on the old one is lost. |
| `make run-display` | As `make run`, with QEMU's screen in a window and a kernel built to keep the last frame, the Swift bird and its full bar, on it for thirty seconds instead of one; resize the window to see the whole screen (docs/TRAPS.md); it closes when the kernel powers off. |
| `make test-quick` | Development checks cover the host tests, the store images, the normal kernel's boot, and three boots on one disk. |
| `make test` | The regular suite in `docs/TESTING.md`, stopping at the first failure. The build-system checks and the long storage traces and boot runs are separate. |
| `make debug` | Starts QEMU halted at reset, waiting for `lldb` on `localhost:1234`, and prints the command that attaches. |
| `make lint` | The formatter, then the source tree's rules (`Tests/Lint/source-checks.sh`) and the boot strings' agreement (`Tests/Lint/boot-strings.sh`). |
| `make help` | Lists the targets with the first sentence of each one's comment in the Makefile. |
| `make tools` | Prints the path and version of every tool in use. Installs nothing. |
| `make clean` | Removes `build/` and `.build/`, after checking `BUILD_DIR`. |
| `make test-console-writers` | Boots a kernel with two writers on one full console channel. Checks that both wake after a drain and that a stop reaches the second. Part of `make test`. |
| `make test-domain-stops` | Boots a kernel that ends typed domains at each of their kernel entries and waits in turn, by a stop or a fault, and checks after each that everything came back. Part of `make test`. |
| `make test-build-system` | Checks the build itself in a scratch copy of the tree. Not part of `make test`. |
| `make test-breakages` | Breaks a copy of the tree in one place at a time, as `Tests/Breakages/` says, and requires that the tests notice. `ONLY=<name>` tries one. Not part of `make test`. |
| `make test-store-images` | Has the store's engine write stores of up to 1 TiB to sparse images, and reads them with a decoder of the host's own. Part of `make test`. |
| `make test-store` | Boots the kernel three times on one disk image, has each boot find the document the one before committed, and go back to its first edition and forward again, and reads the store from the host after each. Part of `make test`. |
| `make test-large-disk` | Boots the kernel twice on one disk of 1 TiB, and reads the store from the host after. Part of `make test`. |
| `make test-unfit-disks` | Boots the kernel on ten disks that may hold no store, read-only, too short, of another format or damaged, and checks that the storage domain leaves its extent alone. Part of `make test`. |
| `make test-storage-faults` | Boots a kernel whose storage domain faults at every point of a commit, and checks that no commit is lost or done twice. Part of `make test`. |
| `make test-storage-limits` | Boots a kernel whose one client of the store reaches every limit of it, and all at once, and checks that each is an error it gets. Part of `make test`. |
| `make test-storage-space` | Boots a kernel whose client commits many times what a small store holds, while the storage domain makes room and faults doing it. Part of `make test`. |
| `make test-storage-pieces` | Boots the normal kernel five times on a store with no two free blocks side by side, where values lie in pieces, and reads it from the host after. Part of `make test`. |
| `make test-large-values` | Boots a kernel whose client writes, changes, cuts and renames values of 17 MB on a small disk, while the storage domain faults, and reads every byte from the host after. Part of `make test`. |
| `make test-storage-recovery` | Boots a kernel on a store damaged in one copy of everything it has twice and in one value, has it read whole beside its clients, and checks that exactly that is found and the copies written again. Part of `make test`. |
| `make test-storage-replay` | Boots a kernel whose client does four random traces that the host wrote into the store, while the storage domain faults in the middle of each, and checks every answer against a model. Part of `make test`. |
| `make test-storage-trace` | Has the store's library do 100,000 random steps on the host with losses of power, damage and lack of room, and shortens what goes wrong. `SEEDS=41-440` does others, `TRACE=<file>` one again. Not part of `make test`. |
| `make test-storage-boots` | Boots the normal kernel 300 times on one small image, in about half an hour. Not part of `make test`. |
| `make test-display` | Boots the kernel with QEMU's monitor on a socket, takes a screenshot while the painter's last frame is on the screen, shown through the display's second life, and checks every pixel. Part of `make test`. |
| `make test-hosted-seam` | Builds everything above `Arch` for macOS against a stub `Arch` (invariant 15). Part of `make test`. |
| `make concurrency`, `make picolibc` | Build the concurrency runtime and the C library from their archives; every kernel build does both first when needed. |
| `make host` | Not defined until the hosted track. |

The independent `Loader/` build uses a separate makefile and the production board layout.
See [the firmware path](docs/ARCHITECTURE.md#uefi-disk-boot) before changing either entry.
Storage tests use the direct boot profile and a separate data disk.

## Layers

Each layer under `Kernel/` is one Swift module, compiled with only the modules it may import on its
search path. `docs/ARCHITECTURE.md`, "Repository map", says what each folder holds.

| Module | Folder | Imports | What it is |
|---|---|---|---|
| `Support` | `Kernel/Support` | nothing of the kernel | Pure logic, tested on the host |
| `Platform` | `Kernel/Platforms/QEMUVirt` | `Support` | What is assumed about the board before the device tree is read |
| `Arch` | `Kernel/Arch/aarch64` | `Support`, `Platform` | Everything that knows the CPU |
| `Drivers` | `Kernel/Drivers` | `Support`, `Platform` | The only code that knows MMIO addresses and register layouts |
| `someOS` | `Kernel/someOS` | `_Concurrency`, `_Volatile` | What a typed domain imports: its capabilities and channels |
| one per library | `Libraries/<Name>` | `_Concurrency` | Pure logic a service and its clients share, such as `StoreFormat`, tested on the host |
| one per protocol | `Protocols/<Name>` | `someOS`, the libraries | The messages of one kind of service, such as `Block`, built in the kernel's package |
| one per domain | `Domains/<Name>` | `someOS`, the protocols, the libraries | The typed domains, built under the domain rules |
| `Core` | `Kernel/Core` | `Arch`, `Drivers`, `Support`, `someOS`, the protocols, the domains | The portable kernel |

Outside `Kernel/`: `Programs` (what boxes run), `Tests`, `Tools` (build steps and the domain rules)
and `artifacts/` (specs, logs, downloads; git-ignored).

The [system name](docs/ARCHITECTURE.md#system-name) used in diagnostics, new documents and
the disk image filename lives in `Kernel/someOS/SystemIdentity.swift`.

## Stable invariants

Read the full [invariants](docs/INVARIANTS.md) before modifying the relevant subsystem.
The following list summarizes each rule.

1. **Dependencies point down:** a layer imports only the layers below it, and `Core` reaches the
   machine only through `Arch` and `Drivers` **(default)**.
2. **Embedded Swift only:** no dependency on the hosted Swift runtime, Foundation or reflection **(default)**.
3. **No heap before the heap:** code that runs before `KernelHeap.start` allocates nothing
   **(default)**.
4. **Interrupt context is bounded:** a handler never allocates, blocks or touches a thread
   **(default)**.
5. **Unsafe is fenced:** raw pointers and MMIO live in small named types; the kernel is built with
   strict memory safety as an error **(default)**.
6. **One owner per resource:** frames, address spaces and handles are `~Copyable` where the
   language allows **(default)**.
7. **Hardware facts are named and cited,** never a bare literal or a value from memory
   **(default)**.
8. **The memory map has one owner:** the linker script and `MemoryMap.swift` **(default)**.
9. **A hang is a failure:** every QEMU run has a timeout and success is an explicit marker
   **(default)**.
10. **Pure logic is tested on the host** **(default)**.
11. **Hardware is discovered, not assumed:** a driver claims its device tree node, once; only what
    the kernel needs before reading the tree lives in `Kernel/Platforms/<board>`.
12. **No user interface and no product policy in the kernel.**
13. **Authority is a capability:** a right is a value handed in by the caller, never looked up by
    name.
14. **Unchecked code runs in a hardware domain:** a box at EL0, in a translation tree of its own.
15. **One source above the bottom layer:** everything above `Arch` and the drivers builds for bare
    metal and for the hosted application.
16. **What a typed domain is built from:** the domain rules, `someOS`, the protocols and the
    libraries, so it cannot forge a capability or reach the kernel.
17. **What lives in a typed domain's arena:** its own objects, tasks and actors, and nothing outside
    points into it.
18. **Who holds a right:** every capability is a slot in one table that records its holder.
19. **What a typed domain's fault ends:** a fault in its own code ends that domain alone; a fault in
    kernel code stops the kernel **(default)**.
20. **What a tick preempts, and what a restart keeps:** only a domain's own code is preempted
    **(default)**.
21. **Which stack a typed domain's code runs on:** its own, through `SP_EL0`.
22. **Kernel code runs under the kernel lock:** given up only for own code, a box and an idle wait.
23. **A device interrupt is a wake-up:** the handler disables the line and records it; thread
    context wakes the driver domain at its next switch.
24. **A device reaches only what it was given:** the kernel writes every DMA address, from a page
    buffer the domain gave up or attached, and frees a buffer's frames only once the device
    returned it or was reset.
25. **A driver's next life starts from a reset device:** it is a new domain on a fresh grant, made
    after the last life's slots closed.
26. **A store's root reaches only durable objects:** objects, flush, superblock, flush, answer.
27. **A store is never formatted over data:** only where the disk is marked as new and the grant lets it.
28. **A digest is a name, not a right:** a session reaches only what its client was shown or stored.
29. **A collection's history only grows:** a commit changes no revision before it.
30. **What is reached is never freed:** only a whole walk over it frees the rest **(default)**.
31. **A block in use is repaired only from its verified twin:** a scrub leaves content with no whole copy alone.

## Milestones

The sequence reflects implementation dependencies **(default)**.
[Architecture](docs/ARCHITECTURE.md) describes the completed work.

### Kernel and device support

| Milestone | Implemented behavior |
| --- | --- |
| M0 · Boot | The AArch64 entry stub reaches Swift. The headless boot test checks serial output. |
| M1 · Exceptions | Exception vectors, `panic` diagnostics, device tree discovery, interrupt controller and timer ticks. |
| M2 · Memory | Physical page allocation, translation tables, MMU and kernel heap. |
| M3 · Threads | Context switching, kernel threads and a scheduler that executes Swift tasks. |
| M4 · [Hardware domains](docs/ARCHITECTURE.md#hardware-domains) | EL0 isolation, trap interface, ELF loading and picolibc. |
| M5 · [Typed domains](docs/ARCHITECTURE.md#typed-domains) | Stages 1–4 cover channels, capability transfers, fault containment, preemption, stop, restart and supervision. |
| M5.5 · Multicore | Per-core timers, run queues, executors and idle threads. The kernel lock serializes kernel state. Typed domains and EL0 programs execute concurrently. Boot tests use two cores by default and four in `test-boot-smp4`. |
| M5.6 · [Driver model](docs/ARCHITECTURE.md#driver-domains) | D1 gives the PL031 driver `DeviceRegisters` and `DeviceInterrupt` capabilities. Shared interrupts wake waiting tasks. D2 transfers `PageBuffer` values under a `PageAllowance`. D3 adds VirtIO MMIO, split rings and an entropy driver using `VirtioDevice`. |

### M6 · Devices

| Stage | Implemented behavior |
| --- | --- |
| E1 | `Supervisor.start(_:grantingEachLife:)` issues a fresh grant after the previous driver releases its device. The entropy driver exercises this path. |
| E2 | One inventory pass discovers VirtIO devices. Each type negotiates its own features. `VirtioChain` and `ChainLayout` describe scatter/gather requests. |
| E3 | The [disk driver](docs/ARCHITECTURE.md#the-disk) serves the `Block` protocol. A host reader checks the data its client writes. |
| E4 | The [display driver](docs/ARCHITECTURE.md#the-display) attaches buffers through `AttachedBuffer`. The kernel supplies the memory entries. `make test-display` checks the resulting pixels. |
| E5 | The painter and compositor use `Screen`. The display restarts during a 120-frame sequence. Reset ends all attachments before the remaining slots close. |

Regression targets cover display refusal (`test-display-refused`), per-request disk replies
(`test-disk-departures`) and reply lengths (`test-short-replies`). `check-virtio.sh` checks
the order of operations on the block device.

### Storage

The [storage domain](docs/ARCHITECTURE.md#the-storage-domain) manages immutable typed
objects addressed by digest, snapshots and transactions.

| Stage | Behavior and verification |
| --- | --- |
| S1–S2 | Host tests exercise power loss at each step of the storage log. The `Store` protocol and an independent reader verify persistence across boots (`test-store`). |
| S3–S4 | Recovery resolves a commit interrupted by a storage domain fault. A second client exercises read-only access and quota errors (`test-storage-faults`, `test-storage-limits`). |
| S5 | Revisions open by number. Restoring an old revision creates a new one. `make run` preserves the disk. |
| S6.1–S6.2 | The format scales to the available space. Tests verify independent decoding, large disks and refusal to overwrite unrecognized media (`test-store-images`, `test-large-disk`, `test-unfit-disks`). |
| S6.3–S6.4 | Retention and reachability determine reclamation. Open sessions pin live data. Deletions can proceed on a full store and clients can wait for space (`test-host`, `test-storage-space`). |
| S6.5–S6.6 | Fragmented and large values support incremental reads and writes (`test-storage-pieces`, `test-large-values`). |
| S6.7 | A separate inspection capability permits concurrent verification and repair from a verified duplicate. The host reader refuses an invalid store (`test-storage-recovery`). |
| S6.8 | Randomized client and disk operations are checked against a model on the host and in the guest (`test-storage-trace`, `test-storage-replay`). |

### Firmware boot and input

The [UEFI boot path](docs/ARCHITECTURE.md#uefi-disk-boot) loads the persistent
kernel from a GPT disk and transfers the firmware memory map (stages 1–5).
The serial console accepts commands from PL011 and an optional
[VirtIO keyboard](docs/ARCHITECTURE.md#keyboard-input). The direct boot profile
retains the demonstrations and storage tests.

### Planned work

- **M7 · Personalities and products.** POSIX processes, Linux binaries and a second product
  composed from the same source tree.
- **Hosted execution** (timing **(default)**). Start with a macOS application running the
  system through the scheduler with a console window. Validate later subsystems in both
  environments. M3 satisfies the initial dependency.

## Change checklist

Add or update a test when touching the boot path, the memory map, page tables, the allocators, the
context switch, exception entry and return, or any `Support` logic. A change to anything the CPU
executes before Swift starts, or to the linker script, needs a headless boot run, not only a build.
Read the group of `docs/TRAPS.md` your change touches before you start.

Preserve unrelated working-tree changes. Build output goes to `build/` and `.build/`; design specs,
logs and scratch files go under `artifacts/` or the system temp directory. Delete the scratch
copies of the repository, builds and logs you made when your task ends; keep only what your report
points to.

Code, comments, symbols, file names and commits are English. Use Russian for project discussions.
[Code style](docs/CODE_STYLE.md) applies to all code here, with a section for assembly, linker scripts
and Makefiles.
