# someOS architecture

someOS runs on QEMU's AArch64 `virt` machine. The kernel manages memory, CPU time
and access to devices. Native services run as **typed domains** in the kernel address
space. Programs that need a separate address space run as **hardware domains** at EL0.
Both receive explicit rights to resources through capabilities.

For a first boot, see the [README](../README.md). For the constraints that must
survive a change, see [Invariants](INVARIANTS.md). The guides below describe the
implementation in this revision.

## Where is X

| Subsystem | Guide | Source entry points |
| --- | --- | --- |
| Firmware and direct boot | [Boot](architecture/Boot.md) | [Loader.swift](../Loader/EFI/Loader.swift), [boot.S](../Kernel/Arch/aarch64/Boot/boot.S), [KernelMain.swift](../Kernel/Core/Boot/KernelMain.swift) |
| Service startup | [System profiles](#boot-profiles) | [Interactive](../System/Profiles/Interactive.swift), [Direct](../System/Profiles/Direct.swift), [Startup](../System/Startup/) |
| Translation, frames and heap | [Memory](architecture/Memory.md) | [Machine+Memory.swift](../Kernel/Arch/aarch64/Memory/Machine+Memory.swift), [KernelHeap.swift](../Kernel/Core/Memory/KernelHeap.swift) |
| Interrupts, cores, threads and tasks | [Scheduling](architecture/Scheduling.md) | [InterruptPath.swift](../Kernel/Core/Interrupts/InterruptPath.swift), [Scheduler.swift](../Kernel/Core/Threads/Scheduler.swift), [KernelExecutor.swift](../Kernel/Core/Concurrency/KernelExecutor.swift) |
| Isolation, channels and supervision | [Domains](architecture/Domains.md) | [TypedDomain.swift](../Kernel/Core/Domains/TypedDomain.swift), [Supervisor.swift](../Kernel/Core/Domains/Supervisor.swift), [Box](../Kernel/Arch/aarch64/Box/) |
| Device discovery, interrupts and queues | [Drivers](architecture/Drivers.md) | [DeviceInventory.swift](../Kernel/Drivers/Discovery/DeviceInventory.swift), [VirtioPort.swift](../Kernel/Core/Devices/VirtioPort.swift) |
| IPv4, ARP, ICMP Echo, UDP and TCP streams | [IPv4 service](architecture/Networking.md#ipv4-service) | [NetworkService](../Domains/Services/NetworkService/), [Transport](../Protocols/Transport/), [IPv4Interface](../Libraries/IPv4/IPv4Interface.swift), [host tests](../Tests/LibraryTests/IPv4/) |
| TCP connections | [TCP library](architecture/Networking.md#tcp-library) | [ConnectionTable](../Libraries/TCP/Table/ConnectionTable.swift), [Connection](../Libraries/TCP/Connection/Connection.swift), [SegmentHeader](../Libraries/TCP/Segments/SegmentHeader.swift), [host tests](../Tests/LibraryTests/TCP/) |
| HTTP requests and responses | [HTTP library](architecture/Networking.md#http-library) | [RequestHeadParser](../Libraries/HTTP/RequestHeadParser.swift), [ResponseHead](../Libraries/HTTP/ResponseHead.swift), [host tests](../Tests/LibraryTests/HTTP/) |
| Publications of a web site | [Site format](architecture/Networking.md#site-format) | [PublicationParser](../Protocols/SiteFormat/PublicationParser.swift), [SiteManifest](../Protocols/SiteFormat/SiteManifest.swift), [host writer](../Tools/site-format.py), [host tests](../Tests/LibraryTests/SiteFormat/) |
| Web site of the product | [Web site](architecture/Networking.md#web-site) | [StaticSite](../Domains/Services/StaticSite/), [RevisionShelf](../Domains/Services/StaticSite/RevisionShelf.swift), [NetworkStartup](../System/Network/NetworkStartup.swift), [Site](../Site/), [site test](../Tests/UEFI/site.py), [publication test](../Tests/UEFI/site-publication.py) |
| Publishing the web site | [Publishing](architecture/Networking.md#publishing) | [SitePublisher](../Domains/Services/SitePublisher/), [host tool](../Tools/publish-site.py), [publisher test](../Tests/UEFI/site-publisher.py), [fault test](../Tests/UEFI/site-faults.py) |
| Ethernet and VirtIO Net | [Networking](architecture/Networking.md) | [NetworkDevice](../Domains/Drivers/NetworkDevice/), [NetworkLink](../Protocols/NetworkLink/), [Ethernet](../Libraries/Ethernet/) |
| Text and boot diagnostics | [Graphical terminal](architecture/Display.md#graphical-terminal) | [BootSession](../System/Sessions/BootSession.swift), [Terminal](../Domains/Services/Terminal/), [RasterText](../Libraries/RasterText/) |
| Foreground applications | [Program launch](architecture/Domains.md#foreground-applications) | [ForegroundProgram](../System/Sessions/ForegroundProgram.swift), [version](../Commands/Version/Version.swift), [runtime](../Runtime/Swift/) |
| Console and keyboard | [Keyboard input](architecture/Drivers.md#keyboard-input) | [Keyboard.swift](../Domains/Drivers/Keyboard/Keyboard.swift), [ShellHost.swift](../System/Sessions/ShellHost.swift) |
| Programs on a data disk | [Installing](architecture/Storage.md#installing-programs) and [launching](architecture/Domains.md#installed-programs) them | [ProgramDisk](../Tools/ProgramDisk/), [ProgramLibrary](../Protocols/ProgramLibrary/), [Programs](../Domains/Services/Programs/), [InstalledLaunch](../System/Sessions/InstalledLaunch.swift) |
| Disk, objects and transactions | [Storage](architecture/Storage.md) | [Disk](../Domains/Drivers/Disk/), [StoreFormat](../Libraries/StoreFormat/), [Storage](../Domains/Services/Storage/) |
| Drawing and software rasterization | [Graphics](architecture/Graphics.md) | [SomeGraphics](../Libraries/SomeGraphics/), [GraphicsDemo](../Tests/Guest/Domains/GraphicsDemo/), [GraphicsBoot](../Tests/Guest/Boot/Graphics/GraphicsBoot.swift) |
| Retained layers and damage | [Layer composition](architecture/Graphics.md#retained-layers) | [LayerScene](../Libraries/SomeGraphics/Layers/LayerScene.swift), [LayerCompositor](../Domains/Services/Compositor/LayerCompositor.swift), [LayerViewer](../Tools/LayerViewer/) |
| Desktop windows | [Desktop](architecture/Graphics.md#desktop) | [WindowManager](../Libraries/SomeGraphics/Windows/WindowManager.swift), [WindowServer](../Domains/Services/Compositor/WindowServer.swift), [DesktopBoot](../Tests/Guest/Boot/Graphics/DesktopBoot.swift) |
| Pointer capture and focus | [Pointer and keyboard](architecture/Graphics.md#pointer-and-keyboard) | [SeatDriver](../Domains/Drivers/Keyboard/SeatDriver.swift), [LayerSeat](../Domains/Services/Compositor/LayerSeat.swift) |
| Frame timing and motion | [Frame timing](architecture/Graphics.md#frame-timing-and-motion) | [FrameTimer](../Tests/Guest/Boot/Graphics/FrameTimer.swift), [FrameLoop](../Domains/Services/Compositor/FrameLoop.swift), [Motion](../Libraries/SomeGraphics/Motion/) |
| Surfaces, composition and scanout | [Display](architecture/Display.md) | [Painter](../Tests/Guest/Domains/Painter/), [Compositor](../Domains/Services/Compositor/), [Display.swift](../Domains/Drivers/Display/Display.swift) |

## Where do I add…?

Each kind of code has one home and one place that registers it. Make stops when a registration
is broken, so a forgotten step fails the build instead of leaving code unbuilt.

| What | Where it lives | What registers it | What checks it |
| --- | --- | --- | --- |
| A command the system ships | `Commands/<Name>/` | A declaration in the `commands` group of [mk/programs.mk](../mk/programs.mk), a case with its ID in both `BundledProgram` enums, a [ShellProgram](../System/Sessions/ShellProgram.swift) in `shipped` and an explicit [session permission](../System/Sessions/ShellRights.swift) | `BundleListTests`, `CommandCatalogTests`, `check-bundle.py`, `test-uefi-kernel` |
| A program only tests run | `Tests/Guest/Programs/<area>/` | A declaration in the `direct`, `efi-probe` or `swift-apps` group, and both enums | `test-boot` or `test-swift-apps` |
| A program installed on a data disk | Its own folder, `Tests/Guest/Installed/<Name>/` for one only tests run | Its name, folder and description in [mk/installed.mk](../mk/installed.mk). It has no ID, and no kernel carries it | `test-program-disk`, `test-installed-programs` |
| A runtime for programs | `Runtime/<Runtime>/`, on the ABI in [Runtime/ABI](../Runtime/ABI/) | The runtime's name in `PROGRAM_RUNTIMES` and its compile and link rules in mk/programs.mk | The boots of its programs |
| A driver domain, one device each | `Domains/Drivers/<Name>/` | `DRIVER_DOMAINS` in [mk/modules.mk](../mk/modules.mk) | `test-fixture`, `test-hosted-seam` and its boot |
| A service domain | `Domains/Services/<Name>/` | `SERVICE_DOMAINS` in mk/modules.mk | The same |
| A domain only tests start | `Tests/Guest/Domains/<Name>/` | `GUEST_DOMAINS` in mk/modules.mk. Only the guest boot scenarios import it | The same. The EFI kernels never build it |
| A library or a protocol | `Libraries/<Name>/` or `Protocols/<Name>/` | `SWIFT_LIBRARIES` or `PROTOCOLS` in mk/modules.mk | Host tests in `Tests/LibraryTests/` for a library |
| A demonstration in the direct boot | `Tests/Guest/Boot/`, by area | A call in [DirectBoot](../Tests/Guest/Boot/DirectBoot.swift), and its lines in [mk/boot-lines.mk](../mk/boot-lines.mk) | `test-boot` and the boot-strings lint |
| A self-test kernel | Its scenario in `Tests/Guest/Boot/`, its arm in the direct profile or `DirectBoot` (early machine failures stay in `KernelMain`) | `SELFTEST_KERNELS`, its define and its profile list in the [Makefile](../Makefile), and a `test-<name>` target | [The self-test kernels](TESTING.md#the-self-test-kernels) |
| Build rules | A public target and its `make help` comment in the root Makefile. The rules of one part of the build in `mk/<part>.mk` | The file's `include` line and the list in the Makefile's header | `test-build-system` and `test-selection` |

Code in `Kernel/Core` that only a test needs belongs in `Tests/Guest/Boot`, behind the condition
of the kernel that runs it. An EFI call into a guest scenario fails to compile.

To start a service, register its domain, then give the selected profile a startup
function that mints only the required grants. List any new system file in the
[Makefile](../Makefile) and the [independent input check](../Tests/Build/check-core-inputs.py).
Exercise loss of the peer and check resource return after stop in a guest scenario.
Adding an executable to the bundle grants no permission to start it.

### Worked example: `version`

1. **Source.** [Version.swift](../Commands/Version/Version.swift) is a Swift program marked
   `@main`. It prints `ProcessInfo`'s system name and version, which the
   [Swift runtime](architecture/Domains.md#swift-application-runtime) reads from
   [SystemIdentity](../Kernel/someOS/SystemIdentity.swift).
2. **Registration.** One line in mk/programs.mk declares it:
   `$(call program,16,version,swift,Commands/Version/Version.swift,commands swift-apps,)`.
   ID 16 is the raw value of `BundledProgram.version` in
   [Kernel/Arch/aarch64/Box](../Kernel/Arch/aarch64/Box/BundledProgram.swift) and in the
   host stub. IDs rise in the order of the declarations and may skip numbers. A new program
   takes an ID above the last one. Removing a program deletes its declaration and both enum
   cases and adds its ID to `PROGRAM_RETIRED_IDS`, which make refuses to give out again. No
   other program's ID changes.
3. **Build.** The `swift` runtime's rules compile the program with
   [Runtime/Swift](../Runtime/Swift/), link it with `Runtime/ABI/box.ld` and strip it. The
   `commands` group puts it in the `product` and `efi-test` profiles, so the EFI kernels carry it.
   The `swift-apps` group adds it to the Swift programs' self-test kernel.
4. **Dispatch.** [ShellSyntax](../Libraries/ShellSyntax/Command.swift) splits a command line into
   the words of up to four commands joined by bars, and knows only the shell's own commands. [Shell](../Domains/Services/Shell/Shell.swift)
   sends any other line to [ShellHost](../System/Sessions/ShellHost.swift) as a request, by name.
   [ShellRights](../System/Sessions/ShellRights.swift) looks the name up in its catalog of
   [ShellProgram](../System/Sessions/ShellProgram.swift) values, checks the launch right and that
   the image carries the program. Only then does the
   [endpoint](../System/Sessions/ShellEndpoint.swift) start a
   [ForegroundProgram](../System/Sessions/ForegroundProgram.swift), whose
   [ProgramGroup](../System/Sessions/ProgramGroup.swift) holds the boxes. `help` asks for the same
   catalog, so the description sits beside the name.
5. **Tests.** `BundleListTests` compares the declaration with both enums.
   [check-bundle.py](../Tests/Programs/check-bundle.py) finds ID 16 in each linked EFI kernel.
   `test-uefi-kernel` types `version` in the product. `test-swift-apps` runs it beside the test
   programs, and `test-console-host` covers the line editor and compares the catalog with the
   inventory.

### Adding a command

The interpreter, its grammar and `help` need no edit. For a command `name`:

1. Write `Commands/<Name>/<Name>.swift`, a type marked `@main`. Its words are in
   `CommandLine.arguments`, its input comes from `readLine()`, and a usage error goes to
   `StandardError` with a nonzero `exit`. [Greet](../Commands/Greet/Greet.swift) does all three.
2. Declare it in mk/programs.mk with the next free ID, in the groups `commands` and `swift-apps`,
   and add the case to both `BundledProgram` enums and to `argument`.
3. Add its ID to the lists in [check-bundle.py](../Tests/Programs/check-bundle.py), which are kept by hand.
   The image now carries the program, and nobody can start it.
4. Declare a `static var` of `ShellProgram` with its name and a description of up to 48 bytes, and
   put it in `shipped`. Set `readsInput` if it reads: a program without it is told at once that
   its input cannot be read. `help` now lists the command, and launching it is refused.
5. Add it to `launches` of each profile in `ShellRights` that may run it. A terminal window gives
   a program no input, so a command that reads stays out of `desktop`.
6. Add it to `shipped` in [product.py](../Tests/UEFI/product.py), with a line that runs it.

## Boot profiles

The firmware and direct boot families share startup code, device discovery,
memory management and scheduling. They differ in who loads the kernel, how the
kernel learns which RAM is available and which services start after initialization.

| | Firmware boot | Direct boot |
| --- | --- | --- |
| Command | `make run-uefi` or `make run-keyboard` | `make run` |
| Entry | EDK II loads the Swift EFI application from a GPT disk | QEMU loads the ELF segments directly |
| RAM ownership | Final EFI memory map and device tree reservations | RAM described by the device tree, excluding reserved regions |
| Disk | Boot image with an EFI System Partition, and an optional data disk | Separate data disk for the storage demonstrations |
| End state | The command prompt stays active until `shutdown` | Demonstrations complete, report their result and power off |

The firmware loader checks the kernel's handoff contract before copying it. This
prevents a direct kernel from treating firmware-owned pages as available memory.
The independent handoff fixture exercises the loader without starting the full kernel.
See [Firmware handoff](architecture/Boot.md#firmware-handoff).

The focused [graphics profile](architecture/Graphics.md) also boots directly,
with a sample sheet, two postcards or the desktop. The desktop variant bundles
the product commands so the terminal can launch a foreground program. It uses a null disk and
accepts a missing GPU. The normal direct profile still requires all three devices.

### What each kernel carries

Each kernel is built with one program profile from mk/programs.mk. The profile names the
inventory groups whose programs the kernel bundles. Every program keeps its build rules
whatever the profile. The [heap retention test](TESTING.md#kernel-heap-retention) uses
`empty` so every workload starts with the same image and no program has run before
the first sample.

| Profile | Groups | Programs (IDs) | Kernels |
| --- | --- | --- | --- |
| `direct` | `direct` | 0–15 | `make build` and `run`, and the self-test kernels that run the direct sequence |
| `product` | `commands` | 16 and 25 | `efi-kernel`, the image, `run-uefi`, `run-keyboard` and `desktop-kernel` |
| `efi-test` | `commands efi-probe` | 8, 16 and 25 | The instrumented EFI kernel |
| `swift-apps` | `direct swift-apps` | 0–29 | The Swift programs' self-test kernel and the separate session fixture |
| `empty` | None | None | The non-desktop graphics, network and domain-stops kernels, and the self-test kernels that stop first |

The build selects a system profile separately from the executable inventory.
`Core` compiles `Kernel/Core` and an explicit set of `System/` files. Both EFI
images select [Interactive](../System/Profiles/Interactive.swift) and build driver
and service domains. The [session fixture](../Tests/UEFI/Session.swift) replaces
only that profile in a dedicated EFI build. Direct images select [Direct](../System/Profiles/Direct.swift)
and add guest scenarios and domains. The [scenario table](architecture/Boot.md#direct-scenarios)
lists the grants and cleanup for each route.

## From reset to a command

1. The entry code sets up the boot stack, exception vectors and translation tables.
   Swift starts with separate permissions for code, constants and writable data.
2. `kernelMain` opens the early serial console. A single `BootAuthority` supplies
   the grants used to adopt memory, discover devices and start the timer.
3. The kernel validates the device tree, claims the console and maps device registers
   as needed. Once the heap owns the frame allocator, Swift code can allocate objects
   in thread context.
4. The scheduler, Swift executor and domain services start. The boot core waits for
   timer ticks and starts the other cores. Each secondary core confirms that its own
   timer works.
5. The firmware profile connects optional input and output and starts a supervised
   [Shell](../Domains/Services/Shell/Shell.swift). On readiness the session presents
   its hardware snapshot and drains the hint and prompt from the new interpreter.

Typing `version` exercises one of two input paths. The PL011 serial port supplies
bytes from the host terminal. The optional VirtIO keyboard supplies key events to a
driver domain, which tracks modifiers and translates key presses into ASCII bytes.
Both paths share one [line editor](../Libraries/ShellSyntax/ConsoleLine.swift).
For `version`, the session launches an EL0 program and drains its console channel.
The boot session sends output to a terminal domain over a bounded channel. At boot
and on `about`, a [snapshot](../Domains/Services/Terminal/BootInfo.swift) supplies both the
plain serial summary and the [text logo panel](../Domains/Services/Terminal/BootPanel.swift).
The terminal keeps a grid and renders a surface for the compositor. The direct boot
demonstration uses the same compositor and display with a different painter.

## Isolation and ownership

A capability represents a right to use a resource. Swift's noncopyable values make
the transfer explicit. Sending a capability over a typed channel moves it away
from the sender. The kernel tracks the underlying slot and who holds it.

| | Typed domain | Hardware domain |
| --- | --- | --- |
| Execution | Embedded Swift, same address space and privilege level as the kernel | EL0 program with its own translation tables |
| Boundary | Restricted imports, compiler checks and domain source rules | CPU privilege, page permissions and a checked trap interface |
| Communication | Typed messages and channels | Calls through `svc` using handles |
| Resource lifetime | Domain arena and capability slots | Private frame budget and handles |

The compiler and the build rules are part of the trust model for typed domains.
The [domain guide](architecture/Domains.md) explains the constraints, the distinction
between a domain fault and a kernel fault, and what supervision can restart.

### Why device reset precedes page reuse

A driver can stop while a device still holds a buffer. Reclaiming the driver's
Swift objects alone cannot end the device's access to those pages. The kernel
therefore retains outstanding buffers, resets the device and only then releases
their frames. A supervisor can issue a fresh grant after cleanup.

This rule connects [page allocation](architecture/Memory.md), [supervision](architecture/Domains.md#typed-domains)
and [VirtIO queues](architecture/Drivers.md#virtio-devices). The display exercises
the same rule with memory that stays attached across multiple commands.

## Scheduling model

Cores share a ready queue. Each has its own running thread, idle thread and timer.
The kernel lock serializes access to shared kernel state. Typed domains can execute their own jobs on different cores
at the same time. The scheduler can preempt that execution at a timer tick.

Interrupt handlers acknowledge devices and publish bounded state. Work that requires
allocation, scheduling or Swift continuations runs in thread context. The kernel's
executor connects Swift tasks to those threads. The [scheduling guide](architecture/Scheduling.md)
follows an interrupt through to a resumed thread or task. The [wake latency
test](TESTING.md#task-wake-latency) measures the delay through task execution.

## Modules and the build

The [Makefile](../Makefile) controls the Swift module search paths. The dependency
graph makes the hardware boundary visible in the source.

| Layer | Responsibility |
| --- | --- |
| [Support](../Kernel/Support/) | Algorithms and state machines shared by kernel code and host tests |
| [Platform](../Kernel/Platforms/QEMUVirt/) | Board constants needed before device discovery |
| [Arch](../Kernel/Arch/aarch64/) | CPU state, translation, exception entry and context switches |
| [Drivers](../Kernel/Drivers/) | Device discovery, register access and transport operations |
| [someOS](../Kernel/someOS/) | Domain-facing capabilities, channels and the link to kernel services |
| [Libraries](../Libraries/) | Pure logic available to services and clients without access to capabilities |
| [Protocols](../Protocols/) | Service messages, including messages that carry capabilities |
| [Domains](../Domains/) | [Drivers](../Domains/Drivers/) of one device each and [services](../Domains/Services/) for other domains and the user |
| [Guest domains](../Tests/Guest/Domains/) | Clients and demonstrations that only the kernel's tests start |
| [Core](../Kernel/Core/) | Resource accounting, machine startup and execution |
| [System](../System/) | Service wiring and the interactive session, compiled into Core under its rules |
| [Guest boot scenarios](../Tests/Guest/Boot/) | Demonstrations and self-test boots, compiled into Core under its rules |

`Core` reaches the machine through `Arch` and `Drivers`. The
[hosted build check](HOSTED_SEAM.md) compiles against the macOS stub to detect new
dependencies on machine-specific interfaces. This check covers compilation only.

[mk/modules.mk](../mk/modules.mk) registers each library, protocol and domain once, by group,
and stops on a repeated name, an empty folder or a folder it does not register. Each group's
modules are built into a folder of their own, and `Core` searches only the folders of the
groups its kernel builds. A guest domain's module left in a reused build directory therefore
cannot satisfy an import in an EFI kernel. `make test-efi-inputs` checks what both EFI kernels'
`Core` was compiled from.

The `someOS` module and service protocols share the kernel's package name.
Driver and service domains compile outside that package, with only the allowed
modules on their search paths. [check-domain.sh](../Tools/check-domain.sh) enforces
the source rules before compilation. The host [Swift package](../Package.swift)
builds the pure logic and its tests separately.

### Build products

- The compiler emits intermediate Swift modules. Compiling `Core` produces the Swift
  object linked with the assembly objects and the embedded concurrency runtime.
  The kernel link must resolve every symbol without a hosted C library.
- [build-concurrency.sh](../Tools/build-concurrency.sh) builds `_Concurrency` and
  `libswift_Concurrency.a` from the pinned Swift sources. The runtime depends on
  [per-thread state](architecture/Scheduling.md#threads).
- [build-picolibc.sh](../Tools/build-picolibc.sh) provides headers and `libc.a` for
  programs on the `picolibc` runtime, with its port in [Runtime/Picolibc](../Runtime/Picolibc/). The
  kernel supplies its own compiler memory routines and allocation hooks.
- [build-step.sh](../Tools/build-step.sh) records the command, input hashes and a
  generation in `.inputs`. Dependent steps check this record. A failed step invalidates
  it. `make -B` forces a rebuild and `make test-build-system` checks incremental builds.
- The root [Makefile](../Makefile) is the only entry point. It holds every public target and
  its `make help` comment, and includes the rules of one part of the build from `mk/`: the
  program inventory ([programs.mk](../mk/programs.mk)), the programs of a data disk
  ([installed.mk](../mk/installed.mk)), the module registry
  ([modules.mk](../mk/modules.mk)) and the lines the boot tests require
  ([boot-lines.mk](../mk/boot-lines.mk)). The test planner reads each revision's includes.
- The [loader build](../Loader/Makefile) produces the EFI application and packages it
  with the firmware kernel. [Toolchain](TOOLCHAIN.md) lists the required archives.

## System name

`SystemIdentity.name` and `SystemIdentity.version` live in
[SystemIdentity.swift](../Kernel/someOS/SystemIdentity.swift). The kernel and loader
compile the same declaration. For a new name, use an ASCII letter followed by letters
or digits. [system-name.sh](../Tools/system-name.sh) reads it for image filenames,
the assembly fixture and test expectations. A version is `N.N.N` with an optional
`-suffix`: Swift programs read it through
[ProcessInfo](architecture/Domains.md#system-information), and the host tests refuse
any other.

Diagnostics can emit the name before the heap starts. New documents use the current
name while stored revisions retain their titles. Swift module and package identifiers,
the EFI directory, ELF note owner and storage signatures have independent identities.

## Verifying changes

Start with the subsystem guide and the relevant [invariants](INVARIANTS.md).
[Testing](TESTING.md) documents the individual targets, expected boot outcomes and
recovery checks. [Known pitfalls](TRAPS.md) covers toolchain and machine behavior
that affects debugging. Update this index and the affected guide alongside the code.
