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
| [Architecture](docs/ARCHITECTURE.md) | Current implementation and source map |
| [Public issues](https://github.com/artemshuba/some-os/issues) | Community reports and feature requests. See [tracking work](AGENTS.md#tracking-work) for planning. |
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
Hardware-isolated domains run standalone Swift applications and foreign code. Both use capabilities to control access to
resources. Start with the [architecture index](docs/ARCHITECTURE.md#where-is-x)
and read the guide for the subsystem being changed.

Include a short explanation of the mechanism with each completed change **(default)**.

## Working choices

- **Language** — [Swift first](docs/INVARIANTS.md#swift-first). Use Embedded Swift
  with a freestanding runtime, without Foundation or reflection **(default)**.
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
| `make run-uefi` | Boots a fresh disposable disk through AArch64 EDK II to the serial prompt. Try `help`, `about`, `version`, `greet` or `shutdown`. The guest serves http://127.0.0.1:8080/ by default. Use `NETWORK=off` to boot without a network card. |
| `make run-site` | As `make run-uefi`, with a data disk that keeps published sites, `build/site-disk.img`, and has the program `stamp` installed. In another terminal `make publish-site` sends the pages of `Site/`, `make rollback-site` goes back and `make site-state` tells the revision. |
| `make run-keyboard` | Shows the text logo and hardware summary. Serial retains full diagnostics. Override the initial mode with `RESOLUTION=1920x1080`. |
| `make run-graphics` | Shows the [software graphics samples](docs/architecture/Graphics.md) in QEMU on a null disk for thirty seconds. |
| `make run-desktop` | Opens Terminal and System at 1280×720. Override with `RESOLUTION=1920x1080`. Try `about` and `version`, drag a title or a lower right corner, and use the bottom strip to restore windows. |
| `make test-desktop` | Checks five desktop modes, terminal output, window gestures, client retirement and recovery. |
| `make run-pointer` | Click or drag either postcard. Use `POINTER=mouse` for relative motion. Escape closes the focused client. |
| `make test-pointer` | Exercises relative, absolute and keyboard-only input with two independent clients. |
| `make test-graphics` | Checks the captured sheet and four negative boots. The verified image is `build/graphics/screen.png`. |
| `make test-terminal` | Checks EFI terminal pixels at five resolutions, scrolling, command editing and three fallback paths. |
| `make test-keyboard` | Exercises keyboard-only input, both input device orders, the serial fallback and switching sources while editing a line. |
| `make efi-kernel` | Builds `build/efi-kernel/kernel.elf` with the handoff contract and the persistent boot path. |
| `make test-efi-inputs` | Builds both EFI kernels and checks their bundles and that their `Core` was compiled without the guest scenarios and domains. Starts no guest. |
| `make test-uefi-kernel` | Tests the real kernel on disposable writable disks, checking EFI memory ownership, both timers, serial and keyboard interaction, and disk preservation. |
| `make test-uefi` | Runs the loader's Swift tests, disk checks and firmware boots, including refusals. Separate from the direct kernel suite. |
| `make test-uefi-direct` | Builds the direct-boot kernel and verifies its refusal by the EFI loader on a temporary disk. |
| `make build` | Builds `build/kernel.elf`: the kernel's Swift modules, one per typed domain, and the assembly of `Arch` and the program bundle. |
| `make run` | Boots the kernel in QEMU with the serial port on the terminal, its disk the image the last run left in `build/disk.img`, so the store lives from run to run; `DISK_SIZE=64G` says how large a new one is, 1 GiB otherwise, in a sparse file; it powers off at the end, so the command returns. |
| `make run-fresh` | As `make run`, with a new disk, which later runs then keep. What was on the old one is lost. |
| `make run-display` | As `make run`, with QEMU's screen in a window and a kernel built to keep the last frame, the Swift bird and its full bar, on it for thirty seconds instead of one; resize the window to see the whole screen (docs/TRAPS.md); it closes when the kernel powers off. |
| `make test-net` | Checks VirtIO Net, ARP, ICMP and UDP over loopback, including overload, expiry and restart. |
| `make test-tcp` | Checks TCP connections to the network service with a scripted peer and with sockets of the host, across a driver fault. |
| `make test-site` | Serves the product's web site to a host client, through faults of the web server and the network driver, and stops it at `shutdown`. |
| `make test-site-publication` | Serves the site published in the store of a data disk, through faults of the storage domain, the web server and the network driver and a restart. |
| `make test-site-publisher` | Publishes sites to the running product and goes back to earlier ones while clients read, and restarts it with the same disk. |
| `make test-site-faults` | Faults the storage domain, the publisher and the network driver around publications, leaves slow clients to the site and cuts the power, on one disk. |
| `make test-shared-disk` | Serves the site and starts installed programs from one data disk: under load, without a network, through faults of the storage domain and with a disk that stops answering. |
| `make test-unfit-disks` | Runs the [storage-only profile](docs/TESTING.md#storage-only-boots) on ten refused disks and a valid store. |
| `make test-plan` | Preview [checks for changed files](docs/TESTING.md#selecting-checks-during-development) and the expected QEMU boot count |
| `make test-affected PHASE=dev` | Run development checks for the changed areas. Add `BASE=HEAD` for uncommitted edits only. |
| `make test-affected` | Run the branch checks before merge, including lint and relevant breakages. Review the plan for indirect consumers. |
| `make test-affected PHASE=integration BASE=<previous-main-sha>` | Check the integrated tree against main as it was before the merge. |
| `make test-quick` | Optional host tests, store images, one full boot and three [focused boots on one disk](docs/TESTING.md#disk-tests). |
| `make test` | The regular suite in `docs/TESTING.md`, stopping at the first failure. The build-system checks and the long storage traces and boot runs are separate. |
| `make debug` | Starts QEMU halted at reset, waiting for `lldb` on `localhost:1234`, and prints the command that attaches. |
| `make lint` | The formatter, then the source tree's rules (`Tests/Lint/source-checks.sh`) and the boot strings' agreement (`Tests/Lint/boot-strings.sh`). |
| `make help` | Lists the targets with the first sentence of each one's comment in the Makefile. |
| `make tools` | Prints the path and version of every tool in use. Installs nothing. |
| `make clean` | Removes `build/` and `.build/`, after checking `BUILD_DIR`. |
| `make concurrency`, `make picolibc` | Build the concurrency runtime and the C library from their archives; every kernel build does both first when needed. |
| `make host` | Not defined until the hosted track. |

When several branches are ready together, follow the
[shared integration workflow](docs/TESTING.md#shared-integration).
One integrator checks the exact combined commit before updating main.

The independent `Loader/` build uses a separate makefile and the production board layout.
See [the firmware path](docs/architecture/Boot.md#uefi-disk-boot) before changing either entry.
Regular storage tests use [focused direct boots](docs/architecture/Boot.md#focused-storage-boots) and a separate data disk.

## Layers

The [module map](docs/ARCHITECTURE.md#modules-and-the-build) explains how Swift
search paths separate kernel code, service protocols and domain implementations.
[Invariant 1](docs/INVARIANTS.md) defines permitted imports. Programs running at EL0
follow the ABI in [Runtime/ABI](Runtime/ABI/) and run on a runtime beside it in [Runtime](Runtime/).
Shipped commands live in [Commands](Commands/), and the programs tests run in
[Tests/Guest/Programs](Tests/Guest/Programs/). The [inventory](mk/programs.mk) declares each one.
Programs that no kernel carries are [installed on a data disk](docs/architecture/Storage.md#installing-programs) by a host tool.
Typed domains live in [Domains/Drivers](Domains/Drivers/), [Domains/Services](Domains/Services/)
and, for those only tests start, [Tests/Guest/Domains](Tests/Guest/Domains/); the
[module registry](mk/modules.mk) names each one's group.
After machine startup the boot thread hands the devices to one selected
[system profile](System/Profiles/). The selected files compile into `Core`.
Direct images include [guest scenarios](Tests/Guest/Boot/). The EFI kernels
use the interactive session and build no guest domain. See
[where to add each kind of code](docs/ARCHITECTURE.md#where-do-i-add) and the
[worked example](docs/ARCHITECTURE.md#worked-example-version) of the `version` command.
The [hardware domain guide](docs/architecture/Domains.md#hardware-domains)
covers their build and calling convention.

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
| M4 · [Hardware domains](docs/architecture/Domains.md#hardware-domains) | EL0 isolation, trap interface, ELF loading and picolibc. |
| M5 · [Typed domains](docs/architecture/Domains.md#typed-domains) | Stages 1–4 cover channels, capability transfers, fault containment, preemption, stop, restart and supervision. |
| M5.5 · Multicore | One shared ready queue and kernel executor, with per-core timers and idle threads. The kernel lock serializes kernel state. Typed domains and EL0 programs execute concurrently. Boot tests use two cores by default and four in `test-boot-smp4`. |
| M5.6 · [Driver model](docs/architecture/Drivers.md#driver-domains) | D1 gives the PL031 driver `DeviceRegisters` and `DeviceInterrupt` capabilities. Shared interrupts wake waiting tasks. D2 transfers `PageBuffer` values under a `PageAllowance`. D3 adds VirtIO MMIO, split rings and an entropy driver using `VirtioDevice`. |

### M6 · Devices

| Stage | Implemented behavior |
| --- | --- |
| E1 | `Supervisor.start(_:grantingEachLife:)` issues a fresh grant after the previous driver releases its device. The entropy driver exercises this path. |
| E2 | One inventory pass discovers VirtIO devices. Each type negotiates its own features. `VirtioChain` and `ChainLayout` describe scatter/gather requests. |
| E3 | The [disk driver](docs/architecture/Storage.md#the-disk) serves the `Block` protocol. A host reader checks the data its client writes. |
| E4 | The [display driver](docs/architecture/Display.md#the-display) attaches buffers through `AttachedBuffer`. The kernel supplies the memory entries. `make test-display` checks the resulting pixels. |
| E5 | The painter and compositor use `Screen`. The display restarts during a 120-frame sequence. Reset ends all attachments before the remaining slots close. |

Regression targets cover display refusal (`test-display-refused`), per-request disk replies
(`test-disk-departures`) and reply lengths (`test-short-replies`). `check-virtio.sh` checks
the order of operations on the block device.

### Storage

The [storage domain](docs/architecture/Storage.md#the-storage-domain) manages immutable typed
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

The [UEFI boot path](docs/architecture/Boot.md#uefi-disk-boot) loads the persistent
kernel from a GPT disk and transfers the firmware memory map (stages 1–5).
The [graphical terminal](docs/architecture/Display.md#graphical-terminal) renders the boot summary and `about` as text cells. The console accepts commands from PL011 and an optional
[VirtIO keyboard](docs/architecture/Drivers.md#keyboard-input). The direct boot profile
retains the demonstrations and storage tests.

### Foreground applications

The [firmware Shell](Domains/Services/Shell/Shell.swift) is a supervised typed
domain. It exchanges bounded messages with [ShellHost](System/Sessions/ShellHost.swift),
which owns the console and enforces the rights selected by the interactive profile.
Run `make test-session` for startup deadlines, fallback, denied effects,
foreground failures, Shell recovery and shutdown. Its isolated EFI profile
uses the `swift-apps` inventory. The firmware console and desktop terminal share
[interactive command permissions](System/Sessions/ShellRights.swift).
The session starts [version](Commands/Version/Version.swift) and
[greet](Commands/Greet/Greet.swift) as independent Embedded Swift executables. Follow
[Adding a command](docs/ARCHITECTURE.md#adding-a-command) for a new one. See [Foreground applications](docs/architecture/Domains.md#foreground-applications)
for the build, grants and lifetime. Programs use `@main`, the standard `print` and `readLine`, `CommandLine.arguments`, classes, arrays,
strings and a small `ProcessInfo`. While a program runs, Ctrl+C stops it and Ctrl+D ends its input. The
[application runtime](docs/architecture/Domains.md#swift-application-runtime) lists what is supported.
Run `make test-swift-apps` to check the runtime and `make test-uefi-kernel` to exercise launches.

### Networking

N1 exercises an optional [VirtIO network device](docs/architecture/Networking.md) in a
dedicated direct boot. A typed driver and its client exchange Ethernet frames on
bounded channels. N2 connects the [IPv4 service](docs/architecture/Networking.md#ipv4-service)
to this link with a controlled monotonic clock. The host checks ARP, ICMP Echo
and UDP Echo on both sides of a driver restart. The service waits for events and deadlines and also
takes TCP connections for servers in other domains, through the Transport protocol. `make test-tcp` checks them on the hardware clock with a scripted peer
and with ordinary sockets of the host. The interactive product serves a [web site](docs/architecture/Networking.md#web-site)
on port 8080 when the machine has a network card, and `make test-site` checks it through faults. With a data
disk the host can [publish](docs/architecture/Networking.md#publishing) another site into the running system.

### Software graphics

[SomeGraphics](Libraries/SomeGraphics/) records bounded local drawing lists and
rasterizes into borrowed memory. [GraphicsDemo](Tests/Guest/Domains/GraphicsDemo/) presents
two frames through the existing compositor and display in a focused direct kernel.
See [Graphics](docs/architecture/Graphics.md) for formats, limits and ownership.

### Hosted build

`make test-hosted-seam` checks that the layers above `Arch` compile against a
macOS stub. See [Hosted execution](docs/HOSTED_SEAM.md) for the limits of this check.
The timing of a runnable hosted environment remains provisional **(default)**.

## Change checklist

Add or update a test when touching the boot path, the memory map, page tables, the allocators, the
context switch, exception entry and return, or any `Support` logic. A change to anything the CPU
executes before Swift starts, or to the linker script, needs a headless boot run, not only a build.
Read the group of `docs/TRAPS.md` your change touches before you start.

Preserve unrelated working-tree changes. Build output goes to `build/` and `.build/`; design specs,
logs and scratch files go under `artifacts/` or the system temp directory. Delete the scratch
copies of the repository, builds and logs you made when your task ends; keep only what your report
points to.

Follow the [language conventions](AGENTS.md#conventions) for the repository and GitHub.
[Code style](docs/CODE_STYLE.md) applies to all code here, with a section for assembly, linker scripts
and Makefiles.
