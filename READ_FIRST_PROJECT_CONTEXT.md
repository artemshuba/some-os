# Read First: someOS Project Context

Read this before changing someOS. It is the map: what the project is, the commands, the layers,
the rules in one line each and where each subject lives in full. It holds no history: git is the
changelog. Last updated: 2026-12-16.

## How to use the documentation

- The owner's current instruction always wins. Docs are written by agents and can be stale: when
  they disagree with the owner or with the code, update the doc — never argue from it.
- Each decision lives in one file; link to it elsewhere instead of restating it. Don't record
  sprint narratives, test counts or line counts.
- Everything marked **(default)** was proposed by Claude on 2026-12-11 and has not been confirmed
  by the owner. Treat it as the working assumption, and say so when a task depends on it.

| File | Owns |
|---|---|
| `READ_FIRST_PROJECT_CONTEXT.md` | This map: the project, the commands, the layers, the rules and milestones in one line each |
| `AGENTS.md` | How work is done in a session, by any agent; `CLAUDE.md` imports it |
| `docs/VISION.md` | The concept and the target architecture |
| `docs/INVARIANTS.md` | The rules every change keeps, in full |
| `docs/ARCHITECTURE.md` | The design of what is built, the repository map and the "where is X" table |
| `docs/TESTING.md` | What `make test` runs and what each step proves |
| `docs/TRAPS.md` | Facts that bite: tools, debugging, the build, Swift under the kernel's flags, memory, threads, tests |
| `docs/TOOLCHAIN.md` | The tools installed, the archives downloaded, the reference documents |
| `docs/CODE_STYLE.md` | How code is laid out, named, documented and tested |
| `docs/HOSTED_SEAM.md` | What `Core` asks of the machine, sorted by whether it carries to a Mac |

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

- **Swift 6.4.3, the swift.org release toolchain,** in
  `~/Library/Developer/Toolchains/swift-6.4.3-RELEASE.xctoolchain`; the Makefile calls its tools by
  full path, never through `PATH`. **QEMU 11.1.4** from Homebrew. `make tools` prints every tool in
  use.
- **Installing or upgrading anything downloads software onto the owner's Mac:** ask the owner
  first, naming the package, its source and its size.
- `docs/TOOLCHAIN.md` lists what is installed and downloaded, and the reference documents facts are
  checked against; `docs/TRAPS.md` lists what bites.

## Build, run and test

Everything goes through the Makefile in the repository root. `build`, `run`, `test`, `debug`,
`lint` and `host` are the contract every agent uses **(default)**. `make help` lists every target.

| Command | What it does |
|---|---|
| `make image` | Creates `build/uefi/someOS.img` with the EFI loader and persistent kernel. Refuses an existing file. |
| `make run-uefi` | Boots a fresh disposable disk through AArch64 EDK II to the serial prompt. Type `help`, `version` or `shutdown`. |
| `make run-keyboard` | Capture keys in the QEMU window via VirtIO. The prompt, echo and responses appear in the launching terminal. |
| `make test-keyboard` | Exercise keyboard-only input, both input device orders, the serial fallback and switching sources while editing a line. |
| `make efi-kernel` | Builds `build/efi-kernel/kernel.elf` with the handoff contract and the persistent boot path. |
| `make test-uefi-kernel` | Tests the real kernel on disposable writable disks, checking EFI memory ownership, both timers, serial and keyboard interaction, and disk preservation. |
| `make test-uefi` | Runs the loader's Swift tests, disk checks and firmware boots, including refusals. Separate from the direct kernel suite. |
| `make test-uefi-direct` | Builds the direct-boot kernel and verifies its refusal by the EFI loader on a temporary disk. |
| `make build` | Builds `build/kernel.elf`: the kernel's Swift modules, one per typed domain, and the assembly of `Arch` and the program bundle. |
| `make run` | Boots the kernel in QEMU with the serial port on the terminal, its disk the image the last run left in `build/disk.img`, so the store lives from run to run; `DISK_SIZE=64G` says how large a new one is, 1 GiB otherwise, in a sparse file; it powers off at the end, so the command returns. |
| `make run-fresh` | As `make run`, with a new disk, which later runs then keep. What was on the old one is lost. |
| `make run-display` | As `make run`, with QEMU's screen in a window and a kernel built to keep the last frame, the Swift bird and its full bar, on it for thirty seconds instead of one; resize the window to see the whole screen (docs/TRAPS.md); it closes when the kernel powers off. |
| `make test-quick` | The tests for every day: the host tests, the store images, the normal kernel's boot, and three boots on one disk. |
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
The regular kernel and the storage test images still use direct boot.

## Layers

Each layer under `Kernel/` is one Swift module, compiled with only the modules it may import on its
search path. `docs/ARCHITECTURE.md`, "Repository map", says what each folder holds.

| Module | Folder | Imports | What it is |
|---|---|---|---|
| `Support` | `Kernel/Support` | nothing of the kernel | Pure logic, tested on the host |
| `Platform` | `Kernel/Platforms/QEMUVirt` | `Support` | What is assumed about the board before the device tree is read |
| `Arch` | `Kernel/Arch/aarch64` | `Support`, `Platform` | Everything that knows the CPU |
| `Drivers` | `Kernel/Drivers` | `Support`, `Platform` | The only code that knows MMIO addresses and register layouts |
| `someOS` | `Kernel/someOS` | `_Concurrency` | What a typed domain imports: its capabilities and channels |
| one per library | `Libraries/<Name>` | `_Concurrency` | Pure logic a service and its clients share, such as `StoreFormat`, tested on the host |
| one per protocol | `Protocols/<Name>` | `someOS`, the libraries | The messages of one kind of service, such as `Block`, built in the kernel's package |
| one per domain | `Domains/<Name>` | `someOS`, the protocols, the libraries | The typed domains, built under the domain rules |
| `Core` | `Kernel/Core` | `Arch`, `Drivers`, `Support`, `someOS`, the protocols, the domains | The portable kernel |

Outside `Kernel/`: `Programs` (what boxes run), `Tests`, `Tools` (build steps and the domain rules)
and `artifacts/` (specs, logs, downloads; git-ignored).

The [system name](docs/ARCHITECTURE.md#system-name) used in diagnostics, new documents and
the disk image filename lives in `Kernel/someOS/SystemIdentity.swift`.

## Stable invariants

One line each; `docs/INVARIANTS.md` holds each rule in full and is the one to read before a change
that touches it, and to change.

1. **Dependencies point down:** a layer imports only the layers below it, and `Core` reaches the
   machine only through `Arch` and `Drivers` **(default)**.
2. **Embedded Swift only:** no runtime, Foundation or reflection **(default)**.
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

The order is **(default)**; it follows what each step needs from the one before. M0–M3 are done
(owner, 2026-12-13). What each built is in `docs/ARCHITECTURE.md`; its history is in git.

- **M0 Boot (done):** toolchain, build, QEMU launch, a boot stub that reaches Swift, a headless
  boot test.
- **M1 Exceptions (done):** vectors, faults and traps through `panic`, the device tree, the
  interrupt controller, a timer tick.
- **M2 Memory (done):** page frames, page tables and the MMU, a kernel heap.
- **M3 Threads (done):** kernel threads, the switch, the scheduler as the executor of Swift's tasks.
- **M4 Hardware domains (done):** boxes at EL0, the trap interface, the ELF loader, picolibc.
- **M5 Typed domains (stages 1–4 built):** typed domains, channels and moving capabilities,
  contained faults, preemption, stop, restart and supervision.
- **M5.5 Cores (done; owner, 2026-12-14):** every core of the machine under one kernel
  lock along the depth boundary, one run queue and one executor for every core, every boot test on
  two cores. Stage 1: a second core starts and ticks on its own timer. Stage 2: the kernel lock,
  a run queue for every core with an idle thread each, the wake-up and stop signals, typed
  domains' own code on several cores at once. Stage 3: boxes on several cores at once, the whole
  boot on four cores (`test-boot-smp4`).
- **M5.6 Driver model (owner, 2026-12-14):** a device's driver as a typed domain, on capabilities
  over its registers, its interrupt line and pages of memory. Stage D1 built: shared interrupts
  delivered as wake-ups, `DeviceRegisters` and `DeviceInterrupt`, a clock domain over the PL031.
  Stage D2 built: `PageBuffer` and `PageAllowance`, pages that move between domains uncopied.
  Stage D3 built: the virtio MMIO transport and split rings in the kernel, `VirtioDevice`, an
  entropy domain over virtio-rng; invariant 24, a device writes only what it was given.
- **M6 Devices** (owner, 2026-12-14; `artifacts/design/m6-devices/spec.md`): drivers that restart
  on a fresh grant, general virtio, a disk, a display and a compositor; the storage model gets its
  own design. Stage E1 built: `Supervisor.start(_:grantingEachLife:)`, the entropy domain
  supervised on fresh grants; invariant 25. Stage E2 built: every virtio device found in one pass,
  features per device type, requests as chains of segments (`VirtioChain`, `ChainLayout`). Stage E3
  built: the disk domain over virtio-blk, its `Block` protocol in the new `Protocols/` layer, the
  scribe as its client, and the host's check of the disk image. Stage E4 built: the display domain
  over virtio-gpu, buffers attached to a device (`AttachedBuffer`), whose memory entries the
  kernel writes, and `make test-display`, which checks a screenshot pixel by pixel. Stage E5
  built: the painter and the compositor over the `Screen` protocol, the display supervised on a
  fresh grant for each life, whose first life faults halfway through 120 frames while the screen
  goes on; a device's reset ends every attachment, and a domain's devices are reset before its
  other slots close. The audit of M6 (2026-12-14) is fixed: a display that refuses its screen no
  longer hangs the boot, the scribe's answers come on a channel per request, the drivers read only
  what their devices say they wrote, and `check-virtio.sh` checks the block device's order; three
  boot tests show it (`test-display-refused`, `test-disk-departures`, `test-short-replies`).
- **Storage** (owner, 2026-12-15; `artifacts/design/storage/spec.md`): immutable typed objects named
  by their hashes, snapshots and transactions, in a supervised domain over the disk. Stage S1
  built: the store's format and log in the new `Libraries/` layer, tested on the host against a disk
  that loses its power at every step. Stage S2 built: the storage domain over the disk, its `Store`
  protocol, the author as its client, and the host's own reader of the store; a document outlives
  the boot (`make test-store`). Stage S3 built: the storage domain is supervised, faults in a commit
  in every boot, and its next life and the author settle what became of it (`test-storage-faults`).
  Stage S4 built: a second client, the reader, gets what its right says and nothing else, and every
  limit of the store is an error its client gets (`test-storage-limits`). Stage S5 built: any older
  revision opens by its number, going back to one is a new revision, and `make run` keeps its disk.
  Stage S6 makes the store fit any disk and free what nothing reaches
  (`artifacts/design/storage-space/spec.md`). S6.1 built: the new format and its engine
  (`make test-store-images`). S6.2 built: the storage domain runs it on the whole disk, whatever its
  size, and leaves one that is not its own as it is (`test-large-disk`, `test-unfit-disks`). S6.3
  built: which older revisions stay, and the walk that frees what nothing reaches, in the library
  (`make test-host`). S6.4 built: the storage domain runs it beside its clients, open sessions keep what
  they reach, a full store takes removals, and a client may wait for room (`test-storage-space`). S6.5
  built: a value that finds no run of free blocks lies in pieces (`test-storage-pieces`). S6.6 built:
  a value may be as large as there is room for, read and written by parts (`test-large-values`). S6.7
  built: who has the right to it has the whole store read beside its clients, and a bad copy is written again from
  its whole twin (`test-storage-recovery`); no tool on the host gets values out of a store that does not open.
  S6.8 built: random traces of what clients and disks do, held against a model, long on the host
  (`make test-storage-trace`) and short in the kernel (`test-storage-replay`).
- **UEFI disk boot** (stages 1–5 built): the Swift loader boots the kernel from GPT, EFI hands
  over memory, and the system stays at a serial command prompt. The direct path keeps its
  demonstrations. See [UEFI disk boot](docs/ARCHITECTURE.md#uefi-disk-boot).
- **M7 Personalities and products:** POSIX processes, then Linux binaries; a second product
  composed from the same tree.
- **Hosted track** (owner, 2026-12-11; its timing is **(default)**): the system up to the scheduler
  in a Mac application with a console window, then every milestone above the bottom layer on both.
  It can start now that M3 is done.

## Change checklist

Add or update a test when touching the boot path, the memory map, page tables, the allocators, the
context switch, exception entry and return, or any `Support` logic. A change to anything the CPU
executes before Swift starts, or to the linker script, needs a headless boot run, not only a build.
Read the group of `docs/TRAPS.md` your change touches before you start.

Preserve unrelated working-tree changes. Build output goes to `build/` and `.build/`; design specs,
logs and scratch files go under `artifacts/` or the system temp directory. Delete the scratch
copies of the repository, builds and logs you made when your task ends; keep only what your report
points to.

Code, comments, symbols, file names and commits are English. Conversation with the owner may be
Russian. `docs/CODE_STYLE.md` applies to all code here, with a section for assembly, linker scripts
and Makefiles.
