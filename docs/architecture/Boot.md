# Boot and firmware handoff

[Architecture](../ARCHITECTURE.md) · [Invariants](../INVARIANTS.md) · [Testing](../TESTING.md)

The firmware profile starts the interactive system. The direct profile runs the
demonstrations and self-tests. Both enter [boot.S](../../Kernel/Arch/aarch64/Boot/boot.S)
and then [KernelMain.swift](../../Kernel/Core/Boot/KernelMain.swift). Their contracts
for memory ownership differ.

- [UEFI disk boot](#uefi-disk-boot) and [handoff format](Boot.md#firmware-handoff)
- [Direct boot](#direct-boot) and [early board assumptions](#early-board-assumptions)
- [Faults](#faults) and terminal diagnostics

## UEFI disk boot

`make image` builds the persistent kernel and packages it in `build/uefi/someOS.img`.
`make run-uefi` uses the current build on a fresh disposable disk with private firmware
variables. An existing image stays as it was. `DATA_DISK=<image>` attaches a second disk, which
the system may write. The direct profile uses a data disk of its own.

1. `Tools/uefi-image.py` creates a sparse, 1 GiB raw GPT disk with a 64 MiB FAT32 EFI System
   Partition at 1 MiB. The rest of the usable space is unassigned. On a fresh QEMU virt VM,
   EDK II finds `\EFI\BOOT\BOOTAA64.EFI` and enters its Embedded Swift thunk.
2. `Loader/EFI/Volume.swift` opens `\SOMEOS\KERNEL.ELF` on the same device through the
   loaded image and simple filesystem protocols. Both the image writer and the loader limit
   the complete kernel file to 16 MiB, including debug data. File pages are temporary. `KernelFile.plan`
   validates the whole ELF before any copy. The loader reserves the 2 MiB tree window and
   4 MiB kernel slot at their link addresses, zeros the image slot, copies the exact PT_LOAD
   bytes and frees file pages.
   All addresses come from linker symbols through `Tools/uefi-layout.py`.
3. `MemoryMap.swift` locates the firmware tree in a readable descriptor. `Pages.swift` uses the
   kernel's own DeviceTree parser and checks reservations. The FDT is copied to the start of
   RAM. The final quarter MiB of the existing tree window holds the handoff page and EFI map.
4. `Loader.swift` refreshes the map and retries ExitBootServices on a stale key, at most three
   attempts. Only that call pair may run after the first attempt. On a permanent failure
   `exit_stop` preserves the reason in x0. On success `start.S` masks exceptions and stops the
   timers, cleans and invalidates caches, turns translation off, invalidates the TLB and branches
   to the checked entry. Both profiles enter the same `boot.S`. Only the EFI kernel has
   the handoff note. The independent ASM recipient remains a fixture for loader tests.

### Firmware handoff

The EFI profile requires one PT_NOTE with type 1, seven name bytes (`someOS` and NUL), padded
to eight, and three little-endian 32-bit words. They are the version 2, header offset from
the FDT base, and image slot length. The loader and the note use `IMAGE_SLOT_SIZE` from
`kernel.ld`. A loader built for a different slot refuses the kernel even when its segments
would fit. A direct kernel without this contract is refused.

The read-only window begins at 0x40000000. Its first 1792 KiB hold the big-endian FDT.
At offset 0x1C0000 a 4 KiB page begins with ASCII `SOMEBOOT`, then six little-endian UInt32
fields at offsets 8 through 28. They give version 2, header page size, FDT byte count,
descriptor version 1, stride and map byte count. A little-endian UInt64 at offset 32 holds
the address of the boot disk's VirtIO MMIO registers, or zero when the loader could not tell.
The remainder is zero. The following
252 KiB hold the final descriptors at firmware stride. There are no input registers to
preserve. The image begins at 0x40200000.

The boot disk's address comes from the firmware's device path for the device the loader was read
from. `DevicePathNode` accepts only the vendor node EDK II uses for a VirtIO MMIO transport, with its
exact type, length and GUID. The path of a disk behind PCI or anything else yields no address.
Version 2 differs from version 1 in this field alone. Each side refuses the other's version.

`Machine.adoptMemory` in the EFI profile requires `FirmwareMemory` to validate the header and
every descriptor, including non-RAM descriptors. LoaderData must cover both reservations
through 0x40600000 exclusive. A small EFI kernel still keeps the unused part of its slot.
The bounded reader accepts at most 512 descriptors in arbitrary order, rejects overlaps and
walks adjacent write-back conventional pages inside the board's RAM. It excludes runtime pages,
the FDT reservation list and static `/reserved-memory` subtrees, rounding reservations outwards.
Dynamic reservations and non-identity translations are refused. Firmware pages remain taken.

The table pool has 17 pages for EFI, including space for a second image leaf table and
fragmented RAM. Only the usable runs are mapped. The first run big enough
holds a bitmap covering the full RAM bank. Every other page of those runs is released once.

### Persistent boot

After adopting the map the kernel discovers the console, interrupt controller and timer.
The EFI path clears inherited peripheral interrupt lines and resets the discovered VirtIO
transports before unmasking interrupts. EDK II disables the PL031 in the FDT. The scheduler
uses the architectural timer on each core. The clock demonstration, the store's clients and display
demonstrations stay in the direct profile.

No component receives a grant for the boot disk. Neither the FDT nor a VirtIO block device says
which disk that is, so the kernel relies on the handoff ([BootDisk](../../Kernel/Support/Virtio/BootDisk.swift)).
`VirtioInventory` resets every device, drops the block device at the handoff's address and keeps
the first other one. It keeps none when the handoff names no disk, or names an address
without a block device: any of the disks could then be the boot disk. The `virtio:` line shows both addresses.

`KernelMain` starts the heap, scheduler, executor and domain services and checks that every
started CPU ticks. The [interactive profile](../../System/Profiles/Interactive.swift)
takes the serial console, starts the optional keyboard and the domains of the
[data disk](Storage.md#the-data-disk-of-the-interactive-system), then connects the display,
compositor and terminal if a GPU is present. The guarded image emits its three
heartbeats before display startup. [BootSession](../../System/Sessions/BootSession.swift)
captures the result for both outputs. Its initializer starts no driver.
[ShellHost](../../System/Sessions/ShellHost.swift) starts the required
[Shell](../../Domains/Services/Shell/Shell.swift) with a fresh pair of channels.
The initial readiness budget is one second. On failure it writes a diagnostic
on serial and unwinds the optional branches before power-off. A ready life
gets the first prompt after the boot snapshot. The host alternates input sources,
reads at most 64 bytes per tick and drains responses before sending another batch. `ConsoleLine` accepts up to 80 printable ASCII characters. CR, LF or CRLF
submit a line. Backspace and Delete edit it. A long line is discarded through the next line
ending. Three commands are built in. `help` lists commands, `about` repeats the boot
summary and `shutdown` requests power-off. Once authorized, shutdown discards the rest of the batch.
The session disables restarts, stops input and gives pending frames up to two
seconds to reach the display. It stops and joins the graphics chain and joins
the keyboard supervisor. The profile then stops the network, the installed programs and the data disk, in this order, before it
asks PSCI to power off. Serial remains
available through cleanup. The [foreground application](Domains.md#foreground-applications)
`version` prints the short banner and exits.
Unknown input leaves a fresh prompt. The [graphical terminal](Display.md#graphical-terminal)
shows the same facts with a text logo. Early diagnostic lines stay on serial. The store on a data disk stays open until `shutdown`, which ends its domains before power-off.

See [Keyboard input](Drivers.md#keyboard-input) for VirtIO detection, key events
and the interaction between the two input sources.

## Early board assumptions

Everything the kernel believes about the board before it can ask is in
`Kernel/Platforms/QEMUVirt`, each fact cited where it is defined:

- where RAM starts, where the loader leaves the device tree and where the kernel is linked
  (`memory-map.ld`), because the kernel must be linked somewhere;
- the early console's registers (`Platform.swift`);
- that PSCI is called through `hvc` (`Platform.FirmwareConduit` in `Platform.swift`).

The last two exist because `panic` must work before and while the device tree is read. A second
board is a second directory; `boot.S` and `kernel.ld` are the same on every AArch64 board.

## Direct boot

1. **ELF loading.** `make run` gives QEMU the kernel as an ELF file. QEMU treats an
   ELF as a bare-metal image (`hw/arm/boot.c`, `arm_setup_direct_kernel_boot`): it copies each
   segment to its address, writes a device tree blob at the start of RAM, and sets the program
   counter to the ELF's entry point. It passes nothing in registers (`hw/arm/boot.c`,
   `do_cpu_reset`).
2. **The state the CPU starts in.** AArch64 at EL1, because `virt` has no EL2 and no EL3 by
   default (`target/arm/cpu.c`, `arm_cpu_reset_hold`); the MMU off; interrupts masked; floating
   point and SIMD instructions trapping (`target/arm/helper.c`, `cpacr_reset`); no stack.
3. **`_start`, in `Kernel/Arch/aarch64/Boot/boot.S`,** does the things Swift code assumes
   already hold:
   1. masks every interrupt class;
   2. lets floating point and SIMD instructions run, because compiled Swift uses SIMD registers
      in ordinary code;
   3. points the stack pointer at the top of the boot stack;
   4. zeroes `.bss` and the boot table pool after it;
   5. points `TPIDR_EL1` at the boot thread's block of thread-local storage, `__boot_thread_block`
      in `.bss`, so thread-local variables work from the first Swift code (see [Threads](Scheduling.md#threads));
   6. installs the exception vectors (`VBAR_EL1`), after step 4 because the fault path keeps a
      flag in `.bss`;
   7. halts if the CPU lacks the 4 KiB translation granule;
   8. builds the boot tables in the first four or five pool pages (see [Translation](Memory.md#translation));
   9. writes `MAIR_EL1`, `TCR_EL1` and `TTBR0_EL1`;
   10. empties the TLB and the instruction cache;
   11. writes `SCTLR_EL1` whole: translation, both caches and WXN on. The next instruction is
       fetched through the tables at the same address;
   12. clears the frame pointer and the link register, and calls `kernelMain`.
4. **`kernelMain`, in `Kernel/Core/Boot/KernelMain.swift`,** is the first Swift code. It first
   maps the early console's page (`Machine.prepareEarlyConsole()`), takes the boot authority
   (`BootAuthority.takeOnce()`), opens the early console with the authority's console grant, and
   asks `Machine` to verify the start state: EL1, `.bss` really cleared (two probe words the boot
   test fills with ones), the compiler's memory routines working, translation, the caches and WXN
   on, and the image mapped as it was linked. Then it prints the banner and the translation line,
   whose machine parts `Machine` writes, and discovers the machine (`discoverMachine`):
   1. reads the device tree through `Machine.deviceTreeBlob()`, a window over the memory
      `memory-map.ld` reserves for it, and checks the whole blob once (`DeviceTree` in
      `Support`);
   2. has `Machine.adoptFirmware` take the PSCI conduit from the tree's `/psci` node;
   3. adopts memory with the authority's memory grant (`Machine.adoptMemory`): checks that the RAM
      the tree describes holds the kernel, maps the rest of it read-write, puts the frame bitmap at
      the start of the larger free stretch, releases every other free frame to a
      `PageFrameAllocator`, and returns `KernelMemory`, which holds the frames and in which drivers
      map their registers;
   4. makes the `DeviceInventory` from the authority's device grant;
   5. claims the node compatible with "arm,pl011", takes its `reg`, mapping it, and hands the
      console over from the early port to the discovered one
      (`Console(discoveredIn:mappingInto:replacing:)`);
   6. prints the memory line from the tree's first memory node, then the page line: how many page
      frames the RAM holds and how many are free;
   7. prepares the ticks (`BootTicks.prepare`, in `BootTicks.swift`): claims the GICv2, mapping
      its registers with a table taken from the page frames, and brings it up, takes the timer
      node's third interrupt, enables it, starts the timer at 100 Hz and prints the timer line;
   8. claims the PL031 clock and inventories the VirtIO slots for the demonstration drivers.
      [Device discovery](Drivers.md#who-owns-a-device) completes while the mapper is available.
   9. transfers `KernelMemory` to `KernelHeap.start` and enables interrupts through `BootTicks.start`.

The boot thread starts the scheduler, Swift executor and domain services. After the
initial timer ticks, [CoreStartup](Scheduling.md#cores) starts the other cores.
The boot thread then hands its noncopyable `DiscoveredMachine` and core count to
`SystemProfile.run`. Exactly one file in [System/Profiles](../../System/Profiles/)
defines that entry for each build. Both profiles run as trusted `Core` code.
The [direct profile](../../System/Profiles/Direct.swift) selects a scenario and owns
the final pass marker or deliberate panic. Early machine failures stay at their
original point in `kernelMain`.

### Direct scenarios

The ordinary direct discovery path still requires the clock, entropy device, block
device and GPU even when a test uses just one of them. The graphics build uses
the optional GPU discovery path. Only direct builds compile [guest boot
scenarios](../../Tests/Guest/Boot/) and search guest domain modules.

| Route | Grant owners and cleanup | Check |
| --- | --- | --- |
| [DirectBoot](../../Tests/Guest/Boot/DirectBoot.swift) | Runs core, heap, thread, task and domain checks, then clock and buffers. [DriverDemonstration](../../Tests/Guest/Boot/DriverDemonstration.swift) hands the devices to [entropy](../../Tests/Guest/Boot/EntropyDemonstration.swift), [disk](../../Tests/Guest/Boot/Storage/DiskDemonstration.swift) and [display](../../Tests/Guest/Boot/DisplayDemonstration.swift) in order. Each joins its participants. The caller checks slots, pages and IRQs. | `test-boot`, `test-panic` |
| [StorageTest](../../Tests/Guest/Boot/Storage/StorageTest.swift) | Owns just the block grant. [Disk](../../Tests/Guest/Boot/Storage/DiskDemonstration.swift) or [storage](../../Tests/Guest/Boot/Storage/StorageDemonstration.swift) runs and checks reset before returning. | `test-store`, `test-unfit-disks` |
| [Network](../../Tests/Guest/Boot/Network/NetworkDemonstration.swift) | Only this scenario takes the optional NIC. [NetworkLife](../../Tests/Guest/Boot/Network/NetworkLife.swift) and [IPv4Life](../../System/Network/IPv4Life.swift) wire the driver and clients. The scenario compares holdings after warmup and at exit. | `test-net` |
| [TCP](../../Tests/Guest/Boot/Network/TransportDemonstration.swift) | Takes the NIC and the entropy device, whose [seeds](../../System/Network/ServiceSeeds.swift) become the service's keys. Two driver lives share one supervisor. The scenario compares holdings at exit. | `test-tcp` |
| [Graphics](../../Tests/Guest/Boot/Graphics/GraphicsBoot.swift) | Reports a missing GPU or grants the GPU to the display. [LayerBoot](../../Tests/Guest/Boot/Graphics/LayerBoot.swift) adds two producers and a restart. Both paths check the port and page accounts after joining. | `test-graphics`, `test-layers` |
| [Stop sweep](../../Tests/Guest/Boot/DomainStops/DomainStopsDemonstration.swift) | Supplies the entropy port to [DeviceStops](../../Tests/Guest/Boot/DomainStops/DeviceStops.swift). [StopRound](../../Tests/Guest/Boot/DomainStops/StopRound.swift) checks each forced ending. | `test-domain-stops` |
| [Swift applications](../../Tests/Guest/Boot/ApplicationsDemonstration.swift) | After the ordinary sequence each child receives the requested console handles. Two rounds check endings, frames, stacks, slots and identifiers. | `test-swift-apps` |

### Focused storage boots

[DirectBoot](../../Tests/Guest/Boot/DirectBoot.swift) first checks for a
[StorageTest](../../Tests/Guest/Boot/Storage/StorageTest.swift). The direct kernel reads the
device tree's unique `/chosen/bootargs` property. Only a complete, NUL-terminated
command line selects a test. Missing, ambiguous or unknown arguments leave the normal
path unchanged. EFI always enters the persistent console.

- `test=storage` starts the storage round directly. The [refusal tests](../TESTING.md#storage-only-boots)
  need an untouched disk, so the scribe never runs.
- `test=disk` starts [DiskDemonstration](../../Tests/Guest/Boot/Storage/DiskDemonstration.swift).
  The ordinary disk path runs the scribe and resets the device before starting storage.
  Specialized kernels retain their own choice of [storage clients](../TESTING.md#disk-tests).

Both paths retain normal device discovery, check device reset, page accounts, buffer
pages, capability slots and interrupt lines, then use the normal shutdown path. They
skip the unrelated domain, application, entropy and display demonstrations.

## Serial output and shutdown

1. **Serial output.** `console.write("…")` is `ByteSink`'s formatting in `Support`. It
   calls `PL011.write`, which puts a carriage return before a line feed, then `PL011.transmit`,
   which waits while the flag register says the transmit queue is full. The byte goes through
   `Register<Data>.store`: one volatile 32-bit store to `0x0900_0000`. QEMU's model of the port
   puts it on the terminal.
2. **Powering off.** `Machine.powerOff` makes the PSCI call `SYSTEM_OFF`: function number
   `0x8400_0008` in `x0`, then `hvc #0`. QEMU serves the call itself (`target/arm/tcg/psci.c`,
   `arm_handle_psci_call`) and exits with status 0. If the call returns, the CPU halts.
3. **`panic`, in `Kernel/Core/Panic/Panic.swift`,** is the one way the kernel stops on an error.
   It masks interrupts, asks the other cores to halt, waits for their acknowledgments (see [Cores](Scheduling.md#cores)), takes the console over through `EarlyConsole.stealForPanic`, prints
   `someOS: PANIC: <reason> (<file>:<line>)`, and powers off.

## Faults

[Vectors.S](../../Kernel/Arch/aarch64/Exceptions/Vectors.S) installs sixteen 128-byte
entries aligned as a table to 2 KiB (Arm ARM D1.4.1.6). The source of the exception
determines the path taken.

| Origin | Synchronous exception | IRQ |
| --- | --- | --- |
| EL1 using `SP_EL1` | `0x200`, fault entry | `0x280`, interrupt entry |
| EL1 using `SP_EL0` during a domain job | `0x000`, fault entry | `0x080`, interrupt entry |
| AArch64 program at EL0 | `box_exit` with the exception reason | `box_exit` with the interrupt reason |

See [interrupt delivery](Scheduling.md#interrupts-and-the-tick) and the
[EL0 return path](Domains.md#hardware-domains).

1. **The fault path** switches to its core's fault stack (8 KiB above a guard page, one per core
   in `.fault_stacks` in `kernel.ld`, indexed by `MPIDR_EL1.Aff0`), so a fault caused by a bad
   stack is still reported, and calls `kernelFault` in
   `Kernel/Core/Boot/KernelFault.swift`. A second fault on a core while one is being reported there halts
   that core; each core has its own word of `arch_fault_in_progress`.
2. **`Machine.fault(vector:)`** reads `ESR_EL1`, `ELR_EL1` and, when the syndrome says it is valid,
   `FAR_EL1`, and returns a `Fault`. `Core` treats an uncontained fault as an opaque value and hands it to
   `panic(_ fault:)`, which prints, for example,
   `someOS: PANIC: read of unmapped memory: address 0x…, core 0, pc 0x…, syndrome 0x…` and powers
   off.
   An abort is named by its fault status and direction: `read of unmapped memory`, `write to
   unmapped memory`, `write to read-only memory`, `execution of unmapped memory`, `execution of
   memory that is not code`; one whose address lies in a stack's guard page is an `overflow of the
   boot stack` or `of the fault stack`. The five fault tests take each on purpose and require its
   exact syndrome; `test-core-fault` takes a read near zero on the second core, whose line says
   `core 1`.
3. **A Swift trap is a fault too.** A failed `precondition` or an overflow compiles to `brk #1`,
   which arrives as a Breakpoint exception: `a run-time check failed: core 0, pc 0x…`.
   `llvm-symbolizer --obj=<absolute path to kernel.elf> <pc>` names the source line.

A contained fault in a [typed domain](Domains.md#typed-domains) ends that job.
`kernelFault` hands control to `OwnCode.contain`, which returns to the saved resume
point on the kernel stack. A fault during interrupt handling belongs to the kernel,
regardless of the interrupted job.

## Current constraints

| Design choice | When to revisit it |
| --- | --- |
| A fault prints one line: no register dump, no backtrace. | The first bug `llvm-symbolizer` on the pc cannot explain. |
| Direct boot relies on QEMU's interrupt reset state. EFI clears peripheral enables and pending bits. Both use Group 0. | Other interrupt controllers or firmware configurations. |
| `panic` waits up to one tick for the other cores to halt, then warns if any failed to respond. | A machine that needs a different stop deadline or a way to halt an unresponsive core. |
| Device tree: a single memory bank, fixed reservations, identity-only reserved ranges, no phandles, 128 children at most. | A device behind a bus, or a second board. |

## Verification

Run `make test-uefi` for the loader, `make test-uefi-direct` for the profile
mismatch and `make test-uefi-kernel` for the persistent kernel. The direct profile
uses `make test-boot`. See [boot outcomes](../TESTING.md#boot-outcomes) for the
serial markers and exception logs that distinguish a pass from an early exit.
