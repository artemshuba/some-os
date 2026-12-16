# someOS Architecture

This guide describes the current implementation and maps its components to source
files. Update it alongside the code. [Vision](VISION.md) covers the target architecture.

Hardware facts cite the source that was read: QEMU's files at tag `v11.1.4`, the PL011 manual
(Arm DDI 0183G), and the Arm ARM (DDI 0487 M.d) for the CPU. The code carries the same citation beside each constant.

## What exists

`make run-uefi` boots the persistent system on QEMU's AArch64 `virt` machine. The serial
terminal shows the [disk boot](#uefi-disk-boot), version and command prompt. Use
`make run-keyboard` to add [VirtIO input](#keyboard-input) from a QEMU window.

The direct profile (`make run`) initializes the kernel, starts secondary cores and
exercises drivers, isolation and storage before powering off. The following transcript
shows selected diagnostics from a successful direct boot.

```
someOS: running on aarch64 at EL1, kernel image 0x…..<0x…, boot stack 0x…..<0x…
someOS: memory 0x0000000040000000..<0x0000000048000000
someOS: timer interrupt 27, counter at 62500000 Hz, ticking at 100 Hz
someOS: tick 1
someOS: tick 2
someOS: tick 3
someOS: cpus: 2 started, each ticking on its own timer
someOS: domains spinner and twin: ran their own code at once, on two cores
someOS: cores: a thread made ready while another core idled ran there before its next tick
someOS: heap: …
someOS: threads: ping 1, pong 1, ping 2, pong 2, ping 3, pong 3
someOS: threads: both finished, stacks returned
someOS: threads: …
someOS: tasks: actor counted 1000
someOS: tasks: group sum 5050
someOS: tasks: slept 3 ticks
someOS: tasks: slept 10 ms from three points of a tick
someOS: tasks: cancelled 41 sleepers
someOS: tasks: a sleeper woke while the queue stayed full
someOS: box first: hello from EL0
someOS: box first: exited with 0
someOS: box hello: hello from a box, in C
someOS: box hello: exited with 0
someOS: box grower: 4 pages of heap, zero and writable
someOS: box grower: 1000 more pages refused, as the budget holds fewer
someOS: box grower: a heap past the stack refused
someOS: box grower: exited with 0
someOS: box heapedge: the most its budget holds, across a table line, after refusals that changed nothing
someOS: box heapedge: exited with 0
someOS: box primes: 2 3 5 7 11 13 17 19 23 29 … 967 971 977 983 991 997
someOS: box primes: 168 primes below 1000, sorted, 4 checks passed
someOS: box primes: the exit handler ran, unflushed
someOS: box primes: exited with 0
someOS: box fpstate: kept its rounding mode, flags and thread word through calls and ticks
someOS: box fpstate: exited with 0
someOS: box fpstate: the kernel kept its own floating-point control, flags and thread word
someOS: box writablecode: not started: a segment is both writable and executable
someOS: box intruder: stopped by a fault: write at 0x0000000040200000
someOS: box hijacker: stopped by a fault: execute at 0x0000000040200000
someOS: box stackrunner: stopped by a fault: execute at 0x000000fffffffff0
someOS: box undefined: stopped by a fault: undefined instruction at 0x0000008000000000
someOS: box sandbox: handle 7 refused, as it was never granted
someOS: box sandbox: kernel memory refused as a buffer
someOS: box sandbox: a buffer past the end of the box refused
someOS: box sandbox: call 99 refused, as there is none
someOS: box sandbox: exited with 0
someOS: box spinner: stopped by its parent
someOS: box left: round 1, my word still mine
…
someOS: box right: round 3, my word still mine
someOS: box left: exited with 0
someOS: box right: exited with 0
someOS: boxes left and right: ran interleaved, each keeping its own word at the same address
someOS: boxes: 300 ran in turn, and every page frame, heap byte, thread stack and identifier came back
someOS: domain greeter: hello from a typed domain: 512 numbers summed to 131328 in 4 tasks
someOS: domain greeter: finished
someOS: domain greeter: its objects lived in its own heap, all freed by its end, and its jobs ran on its own thread
…
someOS: domain overflow: stopped by a fault: a run-time check failed at 0x…
someOS: domain recursion: stopped by a fault: its stack overflowed at 0x…
someOS: domain hog: stopped by a fault: its heap ran out, asking for 8224 bytes
someOS: domains: 200 faulted in turn; every page frame, heap byte, thread stack and capability came back, and no task leaked into another thread
someOS: domain spinner: life 1 stopped by its parent
someOS: domain spinner: spun without awaiting for ticks, while other domains ran their jobs beside it
someOS: domain client: asked the counter 10 times, got 10 answers across 1 restart
someOS: domain counter: life 1 stopped by a fault: a run-time check failed at 0x…
someOS: domain counter: life 2 finished
…
someOS: domain crasher: its supervisor gave up after 3 restarts in 100 ticks
someOS: domains under supervision: every capability and thread stack came back
someOS: BOOT PASS
```

Two cores run, under one kernel lock that typed domains' own code runs without. Interrupts are
masked until the interrupt controller and the timer are set up, and then each core's timer
interrupts it 100 times a second. A CPU fault or a
failed Swift run-time check prints its cause through `panic` and powers off, unless a typed
domain's own code took it: then it ends that domain alone. Every right to touch
hardware comes from one value that exists once per boot. The kernel reads the device tree QEMU
leaves in RAM: it takes the firmware's conduit, the size of memory and the console from it, and
each device in it can be claimed once. The interrupt controller (a GICv2) and the timer's
interrupt come from the device tree too. Translation is on before any Swift runs: the kernel is
mapped at its own addresses with the protection each part needs, and a device's registers are
mapped when its driver claims them. Free RAM is mapped too, and a bitmap allocator hands out its
page frames. A first-fit heap over those frames gives Swift its classes and collections once the
devices are claimed. Kernel threads take turns on it, each on a stack of its own with an unmapped
guard below; a thread runs until it gives the CPU away, since the kernel is not preemptible (a
typed domain's own code is, at every tick).
Swift's tasks and actors run on one of those threads, the executor, with the concurrency runtime
built from Swift's sources. A program can run in a box, a hardware domain: at EL0, in an address
space of its own, reaching the kernel only through `svc` and only with the capabilities it was
handed. A Swift module can run as a typed domain: in the kernel's address space, on a thread and
in a heap of its own, kept to its capabilities by the compiler, ended alone when it faults,
preempted when it does not await, and restarted by a supervisor with the capabilities it was
granted.

## System name

`SystemIdentity.name` in `Kernel/someOS/SystemIdentity.swift` is the display name. Change its
literal once, using an ASCII letter followed by letters or digits. Core's `writeDiagnostic`
writes the name, separator and message as static bytes, even before the heap exists and in a
panic. The EFI loader compiles the same Swift file and writes to ConOut. Author converts the
name to a String when making a new document. Stored revisions keep their original titles.

`Tools/system-name.sh` reads that declaration for the image filename, the assembly fixture and
test expectations. The Swift module and package identifiers, the EFI directory and ELF note
owner, and the storage format signatures are independent of the display name.

## UEFI disk boot

`make image` builds the persistent kernel and packages it in `build/uefi/someOS.img`.
`make run-uefi` uses the current build on a fresh disposable disk with private firmware
variables. An existing image stays as it was. The direct profile uses a separate data disk.

1. `Tools/uefi-image.py` creates a sparse, 1 GiB raw GPT disk with a 64 MiB FAT32 EFI System
   Partition at 1 MiB. The rest of the usable space is unassigned. On a fresh QEMU virt VM,
   EDK II finds `\EFI\BOOT\BOOTAA64.EFI` and enters its Embedded Swift thunk.
2. `Loader/EFI/Volume.swift` opens `\SOMEOS\KERNEL.ELF` on the same device through the
   loaded image and simple filesystem protocols. Both the image writer and the loader limit
   the complete kernel file to 16 MiB, including debug data. File pages are temporary. `KernelFile.plan`
   validates the whole ELF before any copy. The loader reserves both 2 MiB windows at their
   link addresses, zeros the image slot, copies the exact PT_LOAD bytes and frees file pages.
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

### Firmware handoff v1

The EFI profile requires one PT_NOTE with type 1, seven name bytes (`someOS` and NUL), padded
to eight, and three little-endian 32-bit words. They are the version 1, header offset from
the FDT base, and image slot length. A direct kernel without this contract is refused.

The read-only window begins at 0x40000000. Its first 1792 KiB hold the big-endian FDT.
At offset 0x1C0000 a 4 KiB page begins with ASCII `SOMEBOOT`, then six little-endian UInt32
fields at offsets 8 through 28. They give version 1, header page size, FDT byte count,
descriptor version 1, stride and map byte count. The remainder is zero. The following
252 KiB hold the final descriptors at firmware stride. There are no input registers to
preserve. The image begins at 0x40200000.

`Machine.adoptMemory` in the EFI profile requires `FirmwareMemory` to validate the header and
every descriptor, including non-RAM descriptors. Both 2 MiB windows must belong to LoaderData.
The bounded reader accepts at most 512 descriptors in arbitrary order, rejects overlaps and
walks adjacent write-back conventional pages inside the board's RAM. It excludes runtime pages,
the FDT reservation list and static `/reserved-memory` subtrees, rounding reservations outwards.
Dynamic reservations and non-identity translations are refused. Firmware pages remain taken.

The table pool has 16 pages for EFI. The 256 MiB QEMU map needed 13, or 14 with a reserved
sentinel just above the image slot. Only the usable runs are mapped. The first run big enough
holds a bitmap covering the full RAM bank. Every other page of those runs is released once.

### Persistent boot

After adopting the map the kernel discovers the console, interrupt controller and timer.
The EFI path clears inherited peripheral interrupt lines and resets the discovered VirtIO
transports before unmasking interrupts. EDK II disables the PL031 in the FDT. The scheduler
uses the architectural timer on each core. The clock demonstration, disk clients and display
demonstrations stay in the direct profile. No component receives a grant for the boot disk.

`KernelMain` starts the heap, scheduler, executor and domain services and checks that every
started CPU ticks. The boot thread hands the serial console to `ProductBoot`. It prints the
version from `SystemIdentity`, reads at most 64 bytes per tick and sleeps through the scheduler
between batches. `ConsoleLine` accepts up to 80 printable ASCII characters. CR, LF or CRLF
submit a line. Backspace and Delete edit it. A long line is discarded through the next line
ending. `help` lists commands, `version` repeats the banner and `shutdown` powers off via PSCI.
Unknown input leaves a fresh prompt. A graphical terminal and the store partition remain future work.

### Keyboard input

`make run-keyboard` adds `virtio-keyboard-device` and opens a QEMU window. Give that
window focus to type. The serial terminal displays the prompt, echo and command results.
`make run-uefi` keeps the headless serial configuration. Both use the same kernel.

1. `VirtioInventory` scans the firmware device tree. Device ID 18 covers keyboards and
   pointing devices. After reset and feature negotiation, `VirtioTransport.isKeyboard`
   selects the `EV_KEY` bitmap and checks for Enter, A and Space before retaining the
   first matching device. The probe leaves the transport reset (VirtIO 1.3, section 5.8).
2. `KeyboardInput` starts a supervised `Keyboard` domain. Each lifetime receives a
   fresh device capability, a 32-page allowance and a typed output channel. The driver
   posts 32 writable buffers to queue zero before reporting readiness. Each exposes
   eight bytes of one page. This costs 128 KiB for the buffers, but lets the existing
   queue code transfer and reclaim each page independently. Key and synchronization
   events require separate buffers.
3. The domain waits for completions in QEMU submission order. Only complete records
   reach `USKeyboard`. It decodes little-endian [evdev key events](https://docs.kernel.org/input/event-codes.html#ev-key),
   tracks both Shift keys and Caps Lock, and maps US printable keys, Backspace and
   Enter to ASCII. Control, Alt and Meta combinations have no bindings. The buffer
   returns to the device before the driver waits for space on the console channel.
4. `ProductBoot` alternates the preferred input source for each byte. Both sources
   edit one `ConsoleLine` within the same 64-byte tick budget. A missing keyboard
   adds no delay. If the driver fails to report readiness within one second, the
   serial prompt proceeds. The keyboard may join later.

There is no hotplug, LED feedback or software repeat timer. Device-supplied repeats
are accepted. QEMU may drop events if all receive buffers are busy.

## The boot path

The following sequence describes the direct profile.

1. **QEMU is the bootloader.1. **QEMU is the bootloader.** `make run` gives QEMU the kernel as an ELF file. QEMU treats an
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
      in `.bss`, so thread-local variables work from the first Swift code (see "Threads");
   6. installs the exception vectors (`VBAR_EL1`), after step 4 because the fault path keeps a
      flag in `.bss`;
   7. halts if the CPU lacks the 4 KiB translation granule;
   8. builds the boot tables in the first four pool pages, one per level (see "Translation");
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
   8. starts the kernel heap (`KernelHeap.start`), which takes `KernelMemory` for good and adds its
      first region; allocation is legal from here, in thread context;
   9. hands the controller, the timer and the line to `InterruptPath` (`BootTicks.start`), which
      unmasks interrupts.

   Then `BootTicks.wait` sleeps in `wfi` and prints a line for each tick the handler counts, until
   three. `CoreStartup.run` starts every other core the device tree describes and waits until each
   has counted three ticks of its own timer (see "Cores"), in one line, and `HeapDemonstration.run` builds a linked list of objects, an array and a dictionary,
   copies an array, and checks that every byte came back, in four lines. Before the ticks,
   `Scheduler.start` made the running code the boot thread; `ThreadDemonstration.run` now spawns
   two threads that write to a shared log in turns, yields until both have finished, and checks
   that their stacks came back; sleeps five ticks while only the idle thread runs; and has a
   producer hand three numbers to a consumer through an `Event` and joins both; then two threads
   check the callee-saved registers across switches; six lines.
   `KernelExecutor.start`, right after the scheduler's, made the executor's thread;
   `TaskDemonstration.run` has ten tasks count on an actor, a hundred sum in a task group; then
   `TaskSleepDemonstration.run` has a task sleep three ticks, sleep 10 ms from three points of a
   tick, each measured on the counter, and cancels one task before it starts and forty while they
   sleep; last, two sleepers, a task and a thread, wake while a spinning task keeps the job queue
   full; six lines. Last, `endBoot` prints the pass marker and asks `Machine` to
   power off. Any failure on the way is a `panic` with the error's reason.
5. **One character's way out.** `console.write("…")` is `ByteSink`'s formatting in `Support`. It
   calls `PL011.write`, which puts a carriage return before a line feed, then `PL011.transmit`,
   which waits while the flag register says the transmit queue is full. The byte goes through
   `Register<Data>.store`: one volatile 32-bit store to `0x0900_0000`. QEMU's model of the port
   puts it on the terminal.
6. **Powering off.** `Machine.powerOff` makes the PSCI call `SYSTEM_OFF`: function number
   `0x8400_0008` in `x0`, then `hvc #0`. QEMU serves the call itself (`target/arm/tcg/psci.c`,
   `arm_handle_psci_call`) and exits with status 0. If the call returns, the CPU halts.
7. **`panic`, in `Kernel/Core/Panic/Panic.swift`,** is the one way the kernel stops on an error.
   It masks interrupts, asks the other cores to halt, waits for their acknowledgments (see
   "Cores"), takes the console over through `EarlyConsole.stealForPanic`, prints
   `someOS: PANIC: <reason> (<file>:<line>)`, and powers off.

## Faults

1. **The vector table,** `arch_vectors` in `Kernel/Arch/aarch64/Exceptions/Vectors.S`, is 2 KiB
   aligned with sixteen 128-byte entries (Arm ARM D1.4.1.6). Each entry puts its own number in
   `x0` and branches to one fault path, except the entries for an interrupt from the current level
   (offset `0x280`, and `0x080` for a typed domain's own code, which runs on `SP_EL0`), which branch
   to the interrupt path (see "Interrupts and the tick"). A synchronous exception from own code
   (offset `0x000`) takes the fault path and is read as the kernel's own (offset `0x200`) is.
2. **The fault path** switches to its core's fault stack (8 KiB above a guard page, one per core
   in `.fault_stacks` in `kernel.ld`, indexed by `MPIDR_EL1.Aff0`), so a fault caused by a bad
   stack is still reported, and calls `kernelFault` in
   `Kernel/Core/Boot/KernelFault.swift`. A second fault on a core while one is being reported there halts
   that core; each core has its own word of `arch_fault_in_progress`.
3. **`Machine.fault(vector:)`** reads `ESR_EL1`, `ELR_EL1` and, when the syndrome says it is valid,
   `FAR_EL1`, and returns a `Fault`. `Core` treats it as an opaque value and hands it to
   `panic(_ fault:)`, which prints, for example,
   `someOS: PANIC: read of unmapped memory: address 0x…, core 0, pc 0x…, syndrome 0x…` and powers
   off.
   An abort is named by its fault status and direction: `read of unmapped memory`, `write to
   unmapped memory`, `write to read-only memory`, `execution of unmapped memory`, `execution of
   memory that is not code`; one whose address lies in a stack's guard page is an `overflow of the
   boot stack` or `of the fault stack`. The five fault tests take each on purpose and require its
   exact syndrome; `test-core-fault` takes a read near zero on the second core, whose line says
   `core 1`.
4. **A Swift trap is a fault too.** A failed `precondition` or an overflow compiles to `brk #1`,
   which arrives as a Breakpoint exception: `a run-time check failed: core 0, pc 0x…`.
   `llvm-symbolizer --obj=<absolute path to kernel.elf> <pc>` names the source line.
5. **A fault never returns.** Nothing resumes after an exception until there is one that must be
   handled and resumed: a page fault or a system call (M4). A fault a typed domain's own code
   takes, when the kernel can contain it, does not return either: `kernelFault` hands it to
   `OwnCode.contain`, which abandons the domain's job to the thread's resume point (see "Typed
   domains"). Only when no exception was already being handled, since an interrupt's handler is
   the kernel's whichever thread it interrupted.

## Who owns a device

- **One root.** `BootAuthority.takeOnce()` (`Kernel/Support/Authority/BootAuthority.swift`)
  returns a value the first time it is called in a boot and `nil` after. The authority holds the
  grants, `~Copyable` values that only that file can make: the early console's, and the
  devices'.
- **A grant is used up.** `EarlyConsole.open(_:)` consumes the console grant, so a second `open`
  does not compile: "'authority' consumed more than once". `Tests/Build/Rejected/` holds that
  attempt, a forged grant, a register window or a register made by hand, a device's registers
  taken from outside `Drivers`, and a panic console whose body returns; `make test` requires each
  to fail to compile.
- **Devices are claimed once, and only by drivers.** `DeviceInventory`
  (`Kernel/Drivers/Discovery/`) consumes the device grant and keeps one bit per child of the root.
  `claim(compatibleWith:)` returns the first enabled, compatible, unclaimed node as a `Device` and
  sets its bit; a second claim of the only console finds nothing: `make test-second-owner` panics
  with "the device tree has no such device". `Device.takeRegisters` hands out each `reg` entry
  once, as an `MMIORegion`, after checking that the window is aligned, not empty, does not wrap,
  and does not overlap the early console's registers while the early console lives, and after
  mapping its pages as device memory through the `DeviceMemoryMapper` it is given, so no window
  exists unmapped. A device nobody claimed stays unmapped.
  `Device.takeInterrupt` hands out each `interrupts` entry once, as an `InterruptLine`. `Device`,
  `claim`, `takeRegisters` and `takeInterrupt` are internal to `Drivers`, so no code outside the
  drivers holds a device, a register window or an interrupt it did not get from a driver.
  `Core` gets the timer's line through one public initializer,
  `InterruptLine(discoveredIn:ofDeviceCompatibleWith:at:)`.
- **The panic console cannot be kept.** `EarlyConsole.stealForPanic(_ body: (consuming Console)
  -> Never) -> Never` gives `panic` its own owner of the port only inside a body that cannot
  return. Before the handover it uses the platform's address; after it, the window the device tree
  gave, which the handover stores as start then size (size 0 means not yet discovered).
- **The flag behind `takeOnce` is compared and exchanged** in one step, so exactly one caller
  gets the authority on any number of CPUs. Exclusive accesses work because the kernel's data is
  Normal, Write-Back memory before Swift runs; `make test-boot-stub-exclusives` checks that
  `_start`, which runs untranslated, holds none.
- **What the compiler does not enforce,** and what guards it instead:

  | Gap | Guard |
  | --- | --- |
  | `stealForPanic`'s body could loop for ever instead of powering off. | `make lint`: only `Panic.swift` may call it. |
  | A second `takeOnce()` compiles; it returns `nil` at run time. | `make lint`: only `KernelMain.swift` may call it. |
  | Any file of `Drivers` could make an `MMIORegion` from an address. | `make lint`: only `EarlyConsole.swift` and `Device.swift` may. |
  | Code holding the inventory could build a second `PL011` from another serial node and hand it to the console's handover, lifting the early console's reservation. | Nothing; only with a second `-serial` port and deliberately written code. |
  | Two device tree nodes may describe overlapping registers. | Nothing; the tree is trusted. |
  | `Core` can claim any unclaimed node by name through `InterruptLine(discoveredIn:ofDeviceCompatibleWith:at:)`, and so take a device away from its driver. It reaches no register; the driver then panics. | Nothing; one caller today. Closed before a typed domain holds an inventory. |
  | `Core` can claim any unclaimed node by name through `DomainDevice(discoveredIn:compatibleWith:mappingInto:)` for a driver domain, its registers mapped. | Nothing; the composition root is its one caller, at boot. |
  | Any file of `Drivers` could make an `InterruptLine` from a number. | `make lint`: only `Device.swift` and `InterruptLine.swift` may. |
  | Thread code could call the interrupt handler. | `make lint`: only the vector table calls `kernelInterrupt`. |
  | Code that says `unsafe` can forge a grant. | `make lint`: only the files `UNSAFE_FILES` lists may say `unsafe`. |
  | A `Register` outlives its window, so a right cannot be revoked. | Nothing yet. |

  The M1 spec (section 4.2) lists every gap.

## Interrupts and the tick

1. **The controller.** `GICv2` (`Kernel/Drivers/Interrupts/GICv2.swift`) claims the node
   compatible with "arm,cortex-a15-gic", takes its two windows (the distributor and the CPU
   interface), unmasks every priority and turns on Group 0 at both. On `gic-version=3` there is
   no such node and the boot panics: `make test-other-controller`. It enables no interrupt
   itself and leaves the enable and group bits as reset left them (IHI 0048B.b Table 4-1, 4.3.4);
   QEMU resets them disabled and into Group 0.
2. **The line.** The timer node's third `interrupts` entry is `<1 11 0x304>` on two cores: a private
   peripheral interrupt, number 11, so ID 16 + 11 = 27. `Device.takeInterrupt` turns the
   binding's cells into an `InterruptID`, and the third cell's low bits into the line's trigger (1
   a rising edge, 4 an active-high level); anything but a private or shared interrupt in range,
   with one of those two triggers, is refused with a typed error. `enable` refuses a shared
   interrupt the same way: a shared line is routed for a driver domain instead (see "Driver
   domains").
3. **The timer.** `Timer` (`Kernel/Arch/aarch64/Timer/`) is the EL1 virtual timer: it reads the
   counter's frequency (62.5 MHz in QEMU), sets the compare value one tick ahead and enables the
   timer, with an `isb` after each write. Every core has its own (Arm ARM D12.1.1) behind the same
   registers, so `Timer` keeps only the tick's length and acts on the calling core's. The interrupt is level-sensitive: it stays asserted
   while the count is past the compare value.
4. **Unmasking.** `InterruptPath.start` stores the controller, the timer, the line and a tick
   counter per core in the one variable exempted with `nonisolated(unsafe)`, then unmasks
   interrupts. It is written once, before any other core starts, and only read after: each core's
   handler borrows it and acts on its own core's banked registers (IHI 0048B.b, 4.1.4) and its own
   atomic counter. A started core turns on its half with `InterruptPath.startThisCore`: its CPU
   interface, its timer and the timer's line in its bank of the distributor.
5. **The entry,** `interrupt_entry` in `Vectors.S`, makes an 800-byte frame on the interrupted
   stack, saves `x0`–`x30`, `ELR_EL1`, `SPSR_EL1`, `FPCR`, `FPSR` and `q0`–`q31` (one macro
   lists them for both save and restore), calls `kernelInterrupt`, restores everything and
   returns with `eret`.
6. **The handler,** `InterruptPath.handle`: reads `GICC_IAR` (a spurious ID ends here), checks
   the interrupt ID and dispatches it. For the timer it moves the core's compare value forward by one tick from its previous
   deadline, read back from `CNTV_CVAL_EL0` (so the tick does not drift, and the line drops before
   the interrupt ends), adds one to its core's tick counter, and writes the same value to
   `GICC_EOIR`. The boot core's count is the kernel's time. A line adopted for a driver domain is
   disabled, recorded in the pending set and completed. A wake signal is completed
   immediately. A stop signal records the core as stopped and halts it. Any other interrupt
   panics. `AcknowledgedInterrupt` is `~Copyable` and `complete` consumes it, so ending
   one interrupt twice does not compile.
7. **The proof.** `make test` requires the timer line and `tick 3`, and
   `check-exception-log.sh --interrupts 3` requires at least three `[IRQ]` exceptions from EL1,
   one return from EL1 for each, and then the power-off call as the last exception of its core;
   with `--cores 2` it allows the call that starts the second core, and that core's IRQ it may be
   serving when the machine stops.

## Cores

1. **Which cores.** `DeviceTree.cores` yields the `reg` of each enabled child of `/cpus` whose
   `device_type` is "cpu" and whose `enable-method` is "psci": its affinity, 0 and 1 on QEMU with
   `-smp 2`. A core is numbered by `MPIDR_EL1.Aff0` (`Machine.coreIndex`), below eight, the most
   a GICv2 serves (IHI 0048B.b, 2.1); `PerCore<T>` is an `InlineArray` with one element per
   number. `verifyStartState` refuses a boot core the kernel cannot number.
2. **Its first thread.** `CoreStartup.run`, on the boot core, makes a thread for each other core
   (`Scheduler.makeCoreThread`), on a thread stack, with the core's Swift entry, and keeps it for
   good. It becomes the idle thread of that core alone.
3. **The firmware call.** `Machine.startCore` issues `DSB ISH`, so every write of the boot core's
   is visible, and makes the PSCI call `CPU_ON` (`0xC400_0003`) with the core's affinity, the
   physical address of `arch_core_start` and the thread's context word as the context ID (PSCI
   DEN0022F.b, 5.6); a refusal is a `CoreStartError`.
4. **`arch_core_start`** (`Boot/boot.S`) is entered with translation and caches off and
   interrupts masked, the context ID in `x0` (6.4.3). It runs `_start`'s own steps, shared as
   macros: floating point, `SP_EL1`, the vectors, the granule check, then the kernel's tables
   (`__boot_tables_start`, ASID 0), `TCR`, `MAIR` and `SCTLR` with translation and both caches
   on. It reads the thread context only after that, once its caches are on. Then it enters
   the thread through `arch_enter_context`, the second half of a switch.
5. **The core's Swift.** `CoreStartup.runStartedCore` turns on its half of the interrupt path (its
   CPU interface, its timer, the timer's line and the two signals below), takes the kernel lock
   and joins the scheduler (`Scheduler.joinThisCore`): its first thread becomes its idle thread.
   The boot core waits, without the lock, until each started core has counted three ticks, at
   most a second, then prints `someOS: cpus: 2 started, each ticking on its own timer`.
6. **The kernel lock** (`Threads/KernelLock.swift`). Every discipline the kernel keeps by hand
   says that thread context never overlaps itself; with several cores that holds because kernel
   code runs only under one lock, a `SpinLock` (`Support`) with the number of the core that holds
   it. The boot core takes it as `kernelMain` starts. A thread gives it up only where it stops
   running kernel code: as it enters a typed domain's own code (`OwnCode.giveKernelLockUp`), as
   it runs a box at EL0 (`HardwareDomain.runWithoutKernelLock`), and while its core waits for an
   interrupt (`KernelLock.waitForInterrupt`); it takes it back before it runs kernel code again: a
   kernel entry from own code (`TypedDomain.asKernel`), a preemption (`OwnCode.yieldPreempted`),
   the end of own code, a box's exit to EL1 for a call, a fault or an interrupt. A switch hands it over: the thread switched to
   goes on holding it on the same core. The lock is taken only once the depth is raised, so a
   tick never preempts a thread that waits for it. `Scheduler` and `KernelHeap` check it
   (`KernelLock.requireHeld`); a second take by one core is a panic, not a hang.
7. **One run queue, an idle thread per core.** `RunQueue` (`Support`) keeps one line of ready
   threads for every core, and for each core its running thread and its idle thread
   (`running(on:)`, `takeNext(on:)`, `join(_:runningIdle:)`). A core whose thread gives way takes
   the thread at the front of the line, or its own idle thread. An idle core masks interrupts,
   gives the lock up and waits in `wfi`, so a signal sent just after the release still ends the
   wait: a pending interrupt ends `wfi` while masked (Arm DDI 0487 M.d, D1.7.2.1).
8. **Signals between cores** (`GICv2+Signals.swift`, `CoreSignal`). A software-generated
   interrupt, written to `GICD_SGIR` with a target list (IHI 0048B.b, 4.3.15); each core learns
   its own target bit from `GICD_ITARGETSR0` (4.3.12). Signal 0 wakes an idle core: the scheduler
   sends it, after a thread is made ready, to as many idle cores as there are ready threads, so a
   woken thread runs at once and not at that core's next tick. Signal 1 stops a core for a panic.
9. **A panic stops the others first.** The first core to panic wins an atomic flag and sends
   signal 1 to every core that joined; each halts in its handler and sets its bit in a mask. The
   panicking core waits up to a tick for every bit, then prints alone; a core that did not stop
   in time is named by a line before the panic's (`someOS: a core did not stop before the
   panic`), which every panic test rejects. A core that panics second halts in silence. A core
   waiting for a lock with interrupts masked checks the flag each time round
   (`pauseOrHaltForPanic`), and pauses with `YIELD` otherwise: under QEMU's single-threaded TCG a
   spinning core takes half the emulated time from the core it waits for.
10. **What a domain's own code shares.** Own code runs on any core, without the lock. Its arena,
    which kernel code on another core may free into, has a lock of its own. Kernel callers
    already hold the kernel lock. Own code takes only the arena lock (`OwnCode.withArena`),
    on the kernel stack at a raised depth. Interrupts remain enabled, but a tick cannot preempt
    the holder. Neither path takes the kernel lock while holding the arena lock.
    Why a job was abandoned is recorded through the thread's fifth word, which points at a
    variable of the `OwnCode.run` that runs it, so two cores abandoning at once write two places.
11. **A box leaves its tree behind.** After each run of a box, `Machine.runBox` switches `TTBR0`
    back to the kernel's tree: the box's thread may next run on another core, and its box end
    there, while a core that kept the box's tree would walk tables given back. A box's code is
    written on one core and may run on another, so the kernel makes it fetchable with
    `IC IALLUIS`, which reaches every core, where `IC IALLU` reaches only its own (Arm DDI 0487
    M.d, D7.5.9.12); `DC CVAU` by address already reaches them all. A box runs without the kernel
    lock, so boxes run on several cores at once; between the release and EL0, and between EL0
    and the take, its thread touches only its own tree and registers.
12. **The proof.** Every boot test runs on `-smp 2` with `-accel tcg,thread=single`, so QEMU logs
    one exception's lines together, and `test-boot-smp4` runs the whole boot on four;
    `test-core-fault` faults on the second core, and requires that the first stopped before the
    panic printed. Each core records the domain it runs after releasing the kernel lock and clears
    the record before waiting to reacquire it. A tick samples the records of two cores
    (`InterruptPath.domainsSeenAtOnce`). The records cover the call into a domain, including
    the transition between EL1 and EL0 for a box. The boot test independently checks that
    QEMU entered EL0 twice before either box exited. Only the twins run together.
    For the wake test, the boot thread lends the lock until another core has ticked and all
    other cores are waiting. Under the lock it reads their tick counts, checks the wait marks
    again, then makes a thread ready. It lends the lock while keeping its own core busy.
    The new thread must run on another core with that core's tick count unchanged.

## The memory map

`Kernel/Arch/aarch64/Boot/kernel.ld` lays out the sections and includes the board's
`Kernel/Platforms/QEMUVirt/memory-map.ld`, which says where RAM starts and where the kernel is
linked. Together they decide every address. `Machine/MemoryMap.swift` is the only
Swift file that reads them, through the 64-bit words that `Machine/cpu.S` stores as data. The
kernel maps everything at its own address, so every address below is both physical and virtual,
and nothing is relocated. This diagram shows direct boot. The [EFI profile](#firmware-handoff-v1)
keeps the whole image slot and derives free ranges and bitmap placement from the firmware map.

```
0x0000_0000  flash, unused; unmapped, so a null pointer faults QEMU docs/system/arm/virt.rst
0x0800_0000  GICv2 distributor and CPU interface: device     QEMU hw/arm/virt.c, base_memmap
             pages mapped when the driver claims them
0x0900_0000  PL011 serial port, 4 KiB: the early console,    QEMU hw/arm/virt.c, base_memmap
             mapped first in kernelMain                      (Platform.swift)
0x4000_0000  RAM_BASE (memory-map.ld); QEMU writes the device tree blob here, 1 MiB at most.
             The whole 2 MiB window is one read-only block
0x4010_0000  unused: room for a larger blob
0x4020_0000  KERNEL_BASE (memory-map.ld) = __kernel_start = _start
               .text    the entry stub first, the vector table on a 2 KiB boundary,
                        the compiler's C routines, then Swift          read-execute
               .rodata  constants, the linker addresses, .swift_modhash  read-only
               .data    initialized data                               read-write, from here
               .got     the addresses of the C globals Swift reads       to __data_end
               .bss     __bss_start ..< __bss_end; a probe word first and last
               .boot_tables  12 pages: the boot tables, then spares for early mappings
             __data_end
               guard    one page, never mapped
               .stack   __stack_bottom ..< __stack_top, 64 KiB, grows down    read-write
               guard    one page, never mapped
               .fault_stacks  8 for 8 cores: a guard page, then 8 KiB    read-write
                             where that core reports a fault
             __kernel_end
               the page frame bitmap, one bit per frame of RAM: 1 page for 128 MiB
               free page frames                                               read-write
0x4800_0000  end of RAM with -m 128M
   …         nothing; RAM and devices must lie below 511 GiB
0x7f_c000_0000  the thread-stack region (MemoryMap.threadStacks), 1 GiB: slot n at
             511 GiB + n × 32 KiB, a 16 KiB guard never mapped, then a 16 KiB stack
             of four page frames, mapped when the slot is first used      read-write
0x80_0000_0000  512 GiB: the end of level 0 entry 0, the kernel's region, and in a box's own
             tree the start of entry 1, the box's region (BoxLayout): its program
             from here, mapped from its frames, nothing else unless it is mapped
0xff_ffff_0000  the box's stack, 64 KiB, below 1 TiB, with 64 KiB never mapped below it
0x100_0000_0000  1 TiB: the end of a box's region
```

- **Why 2 MiB above the start of RAM.** QEMU's device tree blob is 1 MiB, and QEMU silently
  leaves it out when the kernel starts less than that above the start of RAM. The comment in
  `kernel.ld` cites the code. The second MiB is slack, and puts the kernel on a 2 MiB boundary
  that one page-table block can map.
- **Code, read-only data, data and each stack start and end on a page,** because a page is the
  smallest stretch with its own permissions. `kernel.ld` asserts every bound.
- **`.got` sits with the writable data** because the linker marks it writable. Nothing writes it
  at run time.
- **Each stack has an unmapped guard page below it.** An overflow faults there instead of
  overwriting what lies below, and the fault path, already on the fault stack, names it. A thread's
  guard is 16 KiB, so a frame up to that size cannot jump it, and the panic names the slot.
- **The thread-stack region is the one part not mapped at itself.** Its stacks are page frames
  from anywhere in RAM; `adoptMemory` and device mappings refuse anything at or above its start.

## Translation

- **Layout.** The kernel runs in the lower half of the address space (`TTBR0_EL1`, 48-bit
  addresses, the 4 KiB granule) at virtual = physical, inside the first 512 GiB, the reach of
  level 0 entry 0. The upper half is closed (`TCR_EL1.EPD1`): any access there faults at level 0.
  The lower half was chosen because Embedded Swift 6.4.3 treats an object whose address has bit
  63 set as immortal, so retain and release would do nothing.
- **Kinds of memory.** `MemoryUse` in `Kernel/Support/Translation` names four: code (read-only,
  executable), constants (read-only), data (read-write) and device (Device-nGnRE, read-write).
  Nothing is both writable and executable, and `SCTLR_EL1.WXN` enforces it even if a table bit
  were wrong. `TranslationDescriptor` encodes each as a VMSAv8-64 descriptor and decodes any
  descriptor back exactly; its host tests pin the raw values `boot.S` writes too.
- **The boot tables.** `boot.S` fills four pages of the pool `kernel.ld` reserves: a table per
  level along the image's walk, one 2 MiB block for the device tree's window, and a level 3 page
  per page of the image, each mapped as what its section is. The pages below the stacks stay
  invalid.
- **Direct-boot free RAM** is mapped by `adoptMemory` in the largest blocks that fit: pages up to the next
  2 MiB boundary in the image's own level 3 table, then 2 MiB blocks; with 128 MiB it needs no new
  table.
- **Later mappings** go through `TranslationTables.map` in `Support`, over the live tables read in
  place (`IdentityTableMemory`), with new tables from the pool (`BootTablePool`) until memory is
  adopted and from the page frames after. A new table is
  filled before it is linked, the writes end with `dsb ish; isb` (`arch_synchronize_tables`), and
  a valid entry is never changed, so no TLB maintenance is ever needed after boot.
- **The audit.** `Machine.verifyStartState` reads `SCTLR_EL1` and `TCR_EL1`, then walks the live
  tables with the host-tested decoder: both ends of each part of the image must translate to
  themselves as what they are, the window as a level 2 block of constants, and both guards must
  be unmapped. A bit `boot.S` and `Support` disagree about stops the boot with a named panic.

## The seam under `Core`

`Core` is written so that a second bottom layer, the hosted one, can stand under it. This is all
it uses from below:

| `Core` uses | Module | On the machine |
| --- | --- | --- |
| `BootAuthority.takeOnce()` | `Support` | the root of every right to touch hardware |
| `EarlyConsole.open(_:)`, given the console grant, giving a `Console` | `Drivers` | the PL011 at the board's early address |
| `EarlyConsole.stealForPanic(_:)` | `Drivers` | a second owner of the port, for `panic` only, in a body that cannot return |
| `DeviceTree`, `Machine.deviceTreeBlob()` | `Support`, `Arch` | the blob QEMU leaves in RAM, read through a checked window |
| `Machine.adoptFirmware(describedBy:)` | `Arch` | takes the PSCI conduit from the tree |
| `Machine.prepareEarlyConsole()` | `Arch` | maps the early console's page |
| `Machine.adoptMemory(_:ram:)`, giving `KernelMemory` | `Arch` | checks RAM holds the kernel, maps free RAM, makes the frame allocator |
| `KernelMemory.pageCount`, `freePageCount`, `takePages(_:)`, `returnPages(_:)`, `memory(of:)` | `Arch` | page frames from a bitmap, as `PageFrameRun`s that cannot be copied or dropped |
| `Heap`, `HeapStatistics` | `Support` | the kernel's heap, over regions of page frames |
| `DeviceInventory`, `Console(discoveredIn:mappingInto:replacing:)` | `Drivers` | claims the console's node, maps it and hands the port over |
| `InterruptController(discoveredIn:mappingInto:)`, `enable(_:)` | `Drivers` | claims, maps and brings up the GICv2, enables one line |
| `InterruptLine(discoveredIn:ofDeviceCompatibleWith:at:)` | `Drivers` | a device's interrupt, taken once |
| `Timer`, given the timer grant | `Arch` | the EL1 virtual timer |
| `Machine.interruptsAreMasked`, `maskInterrupts()`, `unmaskInterrupts()`, `waitForInterrupt()` | `Arch` | `DAIF` and `wfi` |
| `Fault`, `Fault.writeDetails(to:)` | `Arch` | a decoded CPU exception, printed by `panic` |
| `Machine.verifyStartState()` | `Arch` | checks for EL1, cleared `.bss`, working memory routines, translation and the image's protection |
| `Machine.writeDescription(to:)`, `writeTranslation(to:)` | `Arch` | architecture, level, image, stack; how code, constants and data are mapped |
| `Machine.powerOff()` | `Arch` | PSCI `SYSTEM_OFF` |
| `Machine.halt()` | `Arch` | masks interrupts and waits |
| `KernelMemory.makeThreadStack()`, `returnThreadStack(_:)`, through `KernelHeap` | `Arch` | a slot of the thread-stack region, its frames mapped on first use |
| `Machine.makeContext(on:entry:)`, `adoptBootContext()`, `switchContext(from:to:)`, `ThreadContext` | `Arch` | the context word and the switch frame of `Threads/context.S` |
| `Machine.calleeSavedRegistersSurvive(_:)` | `Arch` | x19–x28 and d8–d15 filled and checked around a call, `Threads/register-check.S` |
| `Machine.counterFrequency`, `readCounter()` | `Arch` | `CNTFRQ_EL0` and `CNTVCT_EL0`, read after an `isb` |
| `CounterSpan` | `Support` | a duration in counts of the counter, rounded up and saturating, tested on the host |
| `RunQueue`, `WaitQueue`, `TaskSleepers`, `ThreadState`, `Schedulable` | `Support` | the scheduler's, the events' and the sleeping tasks' decisions, tested on the host |

The bottom layer calls four symbols, C calling convention: `kernelMain`, with no arguments, and
`kernelFault`, with the vector's number, which never return; `kernelInterrupt`, with no arguments,
which returns whether to preempt the interrupted code; and `kernelPreempted`, with no arguments,
from `arch_preempted` on the preempted thread, which returns when the thread is to go on.

- `Core` names no bottom-layer type and holds no machine concept: no exception level, no linker
  address, no register. It holds the console as an inferred type and uses it only as a
  `ByteSink`. `make lint` checks this.
- An error the bottom layer reports to `Core` has `reason: StaticString`, so `Core` can pass it
  to `panic` without knowing its type.
- This is a handful of functions and not a protocol on purpose. The protocol is designed when the hosted
  track starts and the interface covers memory, time and threads.
- The table holds what `Core` took up to M3. Boxes (M4) and typed domains' own code (M5) added more:
  the abandonable call, the thread words, the own-code stack, the box's address space and run. The
  whole interface is what `Kernel/Arch/host-stub` declares. `make test-hosted-seam` builds
  everything above `Arch` for macOS against that stub on every `make test`, so a name `Core` starts
  to use that the host would have to give is seen at once. `docs/HOSTED_SEAM.md` sorts every name
  by whether its meaning carries to a Mac, with the fix for each that does not.

## Modules and the build

- **Each layer is one Swift module, five in all:** `Support` imports nothing from the kernel
  (only the standard library's `Synchronization`), `Platform` imports `Support`, `Arch` and
  `Drivers` import `Support` and `Platform`, and `Core` imports `Support`, `Arch` and `Drivers`,
  and `_Concurrency`, never `Platform`. Each is compiled with only its dependencies on its search
  path.
- **Typed domains add a module each, over one more.** `someOS` imports only `_Concurrency` and is
  built with the kernel's package name, `someOSKernel`, as `Core` is. A domain in `Domains/` is
  built after it, with `someOS`, the protocols, the libraries and the runtime's module alone on its
  search path and without the
  package name, and only after `Tools/check-domain.sh` passed its sources (see "Typed domains").
  `Core` imports each domain, to start it.
- **Libraries sit under both.** A library in `Libraries/` is pure logic that a service and its
  clients share, such as `StoreFormat`, how a store lies on a disk. It is built under the domain
  rules with the runtime's module alone on its search path, so it can name no capability, and it is
  tested on the host. `Support` is not for this: it holds the kernel's own logic, which no domain
  may reach.
- **Protocols sit between them.** A protocol in `Protocols/` is the messages of one kind of
  service, such as `Block`'s `BlockRequest` and `BlockReply`, which the domain serving it and its
  clients both import. A message that carries a capability needs a witness only the kernel's
  package can make, so a protocol is built with the package name, after `someOS`, importing it
  and the libraries alone and passing the domain rules; lint keeps it from naming a slot or the kernel's link
  (`PROTOCOL_FORBIDDEN_WORDS`), so it describes capabilities and makes none. A domain may import
  the protocols and the libraries besides `someOS` (`check-domain.sh --imports`).
- **Embedded Swift generates all code in the last step.** `Support`, `Arch` and `Drivers` are
  emitted as module files only. `Core` is compiled last into the one Swift object, which then
  holds the code of all five modules and of the standard library parts they use.
- **The link** takes that object, the assembly objects and the concurrency runtime's archive,
  with no C library and no tolerance for an undefined symbol.
- **The concurrency runtime is built first, once.** `build/concurrency/` holds the `_Concurrency`
  module, on `Core`'s search path only, and `libswift_Concurrency.a`. One build step writes both:
  `build-step.sh` records it beside the library, with the archive and the script as inputs and the
  toolchain and the SDK in its command, and forces it when the module is missing. `Core` lists the
  module among its inputs, by its bytes (see "Tasks").
- **picolibc is built first too, once.** `Tools/build-picolibc.sh` checks the archive's SHA-256,
  unpacks it into `build/picolibc-source/` and runs picolibc's own CMake build with the
  toolchain's `clang` for the kernel's target, into `build/picolibc/`: `libc.a` and the headers,
  with the headers' digests. One build step, like the runtime's, forced when a header is gone or
  changed; only the programs in `Programs/standard/` use it.
- **Each build step checks the command and input contents.** `Tools/build-step.sh` records
  the arguments, SHA-256 digests and a generation beside each successful output in `.inputs`.
  Dependents also check that record. This catches edits within one second on GNU Make 3.81,
  additions, deletions and flag changes. A failed step invalidates its record before running.
  `make -B` forces every step. `make -n` lists the checks even on an up-to-date tree.
  `make test-build-system` exercises incremental builds and refuses clean paths through symlinks.
- **The compiler expects three C functions:** `memset`, `memcpy` and `memmove`. They are in
  `Runtime/CompilerRuntime.S`, in assembly, a byte at a time, because a loop written in Swift
  would be compiled into a call to the function being written. The runtime's allocation
  functions are Swift, in `KernelHeap+RuntimeHooks.swift` (see "The heap").

## The heap

Swift allocates through three C functions, and the kernel defines them, in
`Kernel/Core/Memory/KernelHeap+RuntimeHooks.swift` and nowhere else (`make lint` checks it, and
that only they call `KernelHeap.allocate` and `deallocate`): `posix_memalign`, which the runtime calls
for every object and every array, dictionary or set storage; `free`, called with no size when the
last reference goes; and `arc4random_buf`, the hash seed, which writes constant bytes so iteration
order is the same on every boot. Kernel code never calls them: it writes Swift.

- **`Heap`, in `Support`,** is a first-fit heap over regions it is given, and is tested on the host.
  Because `free` gets no size, every block carries a 16-byte header: its size, with bit 0 for "in
  use", and a check word, the header's own address exclusive-or a constant. Blocks are multiples of
  16 bytes, at least 32. One free list, in address order, runs through the free blocks' first
  payload word. Allocation takes the first block that fits, places an aligned payload so that the
  gap in front is zero or a whole free block, and splits off a tail of 32 bytes or more. Freeing
  checks the header, so a double free or a foreign pointer traps instead of corrupting the list,
  and merges with the free blocks it touches. Each region starts with a 32-byte header that records
  its page frames, so blocks of two regions never touch.
- **`KernelHeap`, in `Core`,** owns the heap and `KernelMemory` together, in one
  `nonisolated(unsafe)` optional: the second hand-made exemption after the interrupt path's
  devices. `start(with:)` moves the memory in and adds a first region of 64 pages. When no block
  fits, the hook takes `max(64, what the request needs)` pages more; when the frames are gone it
  panics. Pages are never given back.
- **Who may allocate.** Thread context after `KernelHeap.start`. Before it, the hook panics with
  `allocation before the kernel heap exists`. In an interrupt, fault or panic it stops with
  `allocation in exception context` (`memory freed in exception context` from `free`).
  `ExceptionContext` keeps one bit per core. All handlers keep IRQs masked until they clear
  their bit or halt. With IRQs enabled, a domain may move between the mask load and the core
  lookup, so the guard ignores the snapshot. With IRQs masked, it checks the calling core's
  bit, since an ordinary thread can also mask IRQs. `make test-exception-migration` exercises
  the move in a domain allocation. `make test-exception-paths` checks the handlers at build time:
  `Tests/Build/exception-paths.sh` walks the direct branches of the disassembly from
  `fault_entry` and `interrupt_entry`, and fails, printing the chain of callers, if it reaches
  `posix_memalign`, `free`, the scheduler (see Threads), or a function that calls through a
  register.
- **Why the boot claims every device before the heap starts.** The heap's state takes
  `KernelMemory` whole, the mapper with it, and getting it back out would need a way to lend it
  that nothing has needed yet. The kernel lock serializes access to the heap and its mapper.

## Threads

A thread is a `KernelThread` (`Kernel/Core/Threads`): a name, a body, a stack and a context. The
kernel is not preemptible, so a thread leaves the CPU only when it yields, sleeps, waits, joins or
returns from its body; an interrupt borrows the CPU and returns it to the thread it interrupted, touching no
thread on the way. The one exception is a typed domain's own code, which a tick preempts (see "Typed
domains"): its thread then yields as kernel code, so every discipline the kernel keeps by hand still
holds.

- **The stacks.** The last gigabyte of the kernel's 512 GiB, `MemoryMap.threadStacks`, is cut into
  32 KiB slots (`ThreadStackLayout`, `Support`): a 16 KiB guard that is never mapped, then a 16 KiB
  stack. `ThreadStackRegion` tracks the slots in a 4 KiB bitmap held inline, so the bookkeeping
  never allocates; slots go out lowest first. The first time a slot is used, `KernelMemory` maps
  four new page frames there; a slot given back keeps them, and the next thread gets it as it is.
  Nothing is ever unmapped, so there is still no TLB maintenance. An overflow faults in the guard,
  and `Fault` reports `overflow of a thread's stack` with the slot.
- **The switch.** A resting thread is a context word, one 64-bit word holding its stack pointer;
  below it lies the switch frame. `arch_switch_context` (`Kernel/Arch/aarch64/Threads/context.S`)
  pushes what a function call must preserve under AAPCS64, `x19`–`x30` and `d8`–`d15`, stores
  `sp` in the running thread's word, loads the other thread's, pops its frame and returns into it.
  The frame also keeps `TPIDR_EL1`, the thread's pointer. Nothing else needs saving, because a
  thread leaves the CPU only by calling the switch. A new thread's word sits below its block at
  the top of its stack, over a frame `arch_make_context` writes, whose `x30` is `arch_thread_start`
  and whose `x19` is the entry; the boot thread's word is in `.bss`.
- **Thread-local storage.** Each thread has a block: a 16-byte control block, then the image's
  `.tbss`, zeroed (`kernel.ld` sizes it as `__thread_block_size`; `.tdata` must stay empty).
  `TPIDR_EL1` points at it, so a thread-local variable is one local-exec access from it. A new
  thread's block is the top of its stack, which `arch_make_context` zeroes; the boot thread's is
  `__boot_thread_block` in `.bss`. Two users today: the concurrency runtime's per-thread state
  (see "Tasks") and the kernel's four thread words (`Threads/abandon.S`): the resume point, the
  kernel depth, the heap the running code allocates from, and the holder whose code runs.
- **The scheduler.** `RunQueue` (`Support`) decides: a thread that gives way joins the end of the
  ready queue and the front one runs; a finished thread goes to a list. `Scheduler` (`Core`)
  applies the decision: it reads both contexts, lets go of the threads, then switches, so no
  reference survives on a finished thread's stack. A thread cannot give back the stack it runs on,
  so whichever thread runs next takes the finished threads' stacks back to `KernelHeap`. The run
  queue is the kernel's third hand-exempted variable: thread context only, under the kernel lock,
  both of which each entry point checks, and never across a switch.
- **Sleeping and the idle thread.** `Scheduler.sleep(ticks:)` files the thread under the tick it is
  due, in a list sorted by tick. The interrupt handler only counts ticks; before every switch the
  scheduler reads the count and moves the due sleepers to the end of the ready queue. When nobody
  is ready a core runs its idle thread, never in the queue: it gives way if anyone is ready, and
  otherwise gives the kernel lock up and waits in `wfi` for the next interrupt, with interrupts
  masked from before the release, so a tick or a signal that lands after its look still ends the
  wait (Cores, item 7).
- **Events and joining.** An `Event` keeps its waiters and one remembered signal in a `WaitQueue`
  (`Support`): a wait with a signal pending takes it and goes on; otherwise the thread blocks
  until a `signal()` makes it ready, first come first served. `wakeAll()` makes all current waiters
  ready without saving another signal. `join()` adds the running thread to
  the target's joiners and blocks; when a thread's body returns, the scheduler makes the joiners
  ready before the thread leaves. That exit is private to `Scheduler`: called from inside a body it
  would never return to the body's frames, whose releases and `defer`s would not run. The body
  itself is let go before it runs, so what it captured goes when it returns, even while someone
  keeps the thread's handle.
- **The switch keeps the callee-saved registers.** The boot checks it: `arch_check_callee_saved`
  (`register-check.S`) fills x19–x28 and d8–d15 with values that depend on the stack, two threads
  yield to each other through it, and each must get its own values back.
- **Handlers stay out.** `make test-exception-paths` refuses any path from the vector table to
  `arch_switch_context` or to any function of `Scheduler`, `Event`, `KernelThread`, `RunQueue` or
  `WaitQueue`, found by demangled name.
- **A switch has two steps.** `RunQueue.depart(_:)` records what becomes of the running thread,
  then the scheduler wakes due threads and tasks, then `takeNext()` chooses. A thread departing
  to wait can be made ready in between, and then it goes on: the executor's thread, about to wait
  for jobs, is woken by the task its own switch resumed.

## Tasks

Swift's `async` functions, tasks and actors run on the kernel's own executor
(`Kernel/Core/Concurrency`). The toolchain ships no concurrency runtime for
`aarch64-none-none-elf`, so the build makes one: `Tools/build-concurrency.sh` compiles the
`_Concurrency` module and the runtime's C++ half from the pinned Swift 6.4.3 source archive with
the toolchain's own compilers, as the stdlib's CMake does for its other embedded targets; `Core`
imports the module and the kernel links the archive.

- **The runtime's state is per thread.** Built with no threads, the runtime keeps the running task,
  the executor tracking and the task-local fallback in three variables it marks
  `SWIFT_THREAD_LOCAL`, which it defines as nothing. The script builds against a copy of the
  runtime's `Threading` headers that defines it as `thread_local`, and compiles with `-mtp=el1`, so
  the three are in `.tbss` and each kernel thread has its own: a domain's thread that switches in
  the middle of a job, and a thread abandoned in the middle of one, leave no task behind on another.

- **The executor.** The runtime hands every job without an executor of its own, a new task, a task
  resumed, an actor's turn, to `swift_task_enqueueGlobalImpl`, which `KernelExecutor.swift`
  defines with `@_silgen_name`, so with the Swift calling convention `ExecutorImpl.h` declares.
  It appends the job and signals an `Event`. The executor's kernel thread runs up to sixteen jobs,
  oldest first, each on `KernelExecutor.shared`, then yields; with no job it waits on the event. So
  the scheduler is the executor's idle state, and threads and tasks share the CPU.
- **Sleeping.** `KernelClock.sleep(ticks:)` files the task's continuation in a `TaskSleepers`
  list (`Support`) under its due tick; `sleep(for:)` files it in a second list under a deadline on
  the system counter, `Machine.readCounter()` plus the duration in counts (`CounterSpan`, rounded
  up, saturating). A duration is never turned into ticks: the tick under way is partly over, and
  after a stall the timer delivers ticks close together. Before every switch the scheduler calls
  `KernelClock.wakeDue(atTick:)`, which takes the due continuations off both lists, reading the
  counter only when the second is not empty, and resumes them, which enqueues their jobs. A
  cancellation handler takes the entry off instead and resumes it with `CancellationError`;
  whoever takes it off resumes it, once. A deadline too far to count never comes; only
  cancellation ends that sleep. `Task.sleep(for:)` is the kernel's extension over the clock, since
  Swift's own is unavailable in Embedded Swift.
- **A task never blocks or switches its thread.** `Scheduler.yield`, `sleep`, `Event.wait` and
  `join` panic while the executor runs a job, before they change anything: blocking the thread
  would stop every task, the one that would wake it included, and switching away mid-job would
  leave the job's flag up while other threads run.
- **What the runtime calls.** `malloc` over the kernel heap, `abort` and `__cxa_pure_virtual` as
  panics, `memset_s`, `strlen` and `strncpy`; its diagnostics (`puts`, `vprintf`, `vsnprintf`)
  come only before an abort, and panic. They are in `RuntimeSupport.swift`.
- **Handlers stay out.** `make test-exception-paths` refuses any path from the vector table to the
  executor, the clock, `TaskSleepers`, or the runtime's `swift_task…`, `swift_job…`,
  `swift_continuation…` and `swift_asyncLet…`.

## Hardware domains

A box runs a program at EL0, in an address space of its own, with only the capabilities its maker
handed it (VISION, principle 2; invariant 14). `Kernel/Core/Domains/HardwareDomain.swift` is the
box as the kernel sees it; the CPU's part is in `Kernel/Arch/aarch64/Box` and
`Exceptions/BoxEntry.S`, the pure logic in `Kernel/Support/Box`.

- **The address space.** Each box has its own level 0 table (`BoxAddressSpace`). Entry 0 is a copy
  of the kernel's entry 0: the same level 1 table, so every kernel mapping, present or later, is
  in every box, and all of them are EL1-only, never executable at EL0 and global. Entry 1 is the
  box's 512 GiB from `0x80_0000_0000`, mapped with the three box uses of `MemoryUse`: `AP[1]` set,
  so EL0 may reach them, `PXN`, so EL1 never runs them, and `nG`, so their TLB entries carry the
  box's address space identifier, 1 to 255, from `KernelMemory`. The region keeps bit 63 clear,
  which an Embedded Swift program in a box will need.
- **Its frames.** A box gets one run of 64 page frames when it is made, and its tables, program,
  stack and heap all come from that run (`BoxFrameBudget`); the whole run goes back when it ends.
  A box that asks for more than its budget is refused; the kernel does not run short.
- **Loading a program.** A program is an ELF executable (`ELFImage`, in `Support`, tested on the
  host against crafted files). The loader takes only a 64-bit little-endian AArch64 `ET_EXEC` with
  no dynamic linking, whose loadable segments each start on a page inside the program area
  (`BoxLayout.programArea`: from 512 GiB up to the stack's guard), go up without sharing a page,
  have no more bytes in the file than in memory, and are never both writable and executable, with
  the entry in an executable one; anything else ends the box before a page is mapped, `not started`
  with the reason. Each segment is mapped for what its flags allow, `boxCode`, `boxConstants` or
  `boxData`, filled with its file bytes and zeroes after them, `.bss` included.
- **A mapping is whole or nothing.** `BoxAddressSpace.load` checks everything before it takes a
  frame or writes an entry: that the pages lie in the region (`BoxLayout.pages`, which refuses a
  count or an address before any arithmetic on it could overflow), that none is mapped, and that
  the budget holds the pages and every table their mapping needs
  (`TranslationTables.newTableCount`, counted on the tree as it is). Nothing between the checks and
  the mapping yields the CPU, so the mapping cannot fail halfway; a refusal leaves the box as it
  was, free to ask again.
- **The heap.** It starts empty on the page above the last segment. `growHeap(pages)` maps that many
  pages of zeroes at its end and returns the new end; zero pages returns the end as it is; a count
  that would reach the stack's guard, or that the budget cannot give with its tables, is refused
  with `noMemory`, and the heap's end stays where it was.
- **Into EL0 and back.** The box's thread calls `Machine.runBox`, and `arch_run_box` pushes the
  thread's callee-saved registers and its interrupt mask, masks interrupts, puts the box's table
  and identifier in `TTBR0_EL1`, loads the box's registers from its frame (`BoxRegisters`, laid out
  by `include/BoxFrame.h`, which the assembly and Swift share) and enters EL0 with `eret`. The
  box's PSTATE is forced to EL0 with interrupts unmasked, whatever the frame holds. When the box
  takes an exception, vector 8 or 9 pushes its x0 and x1 on `SP_EL1`, which still points at what
  `arch_run_box` saved, and `box_exit` stores every register of the box in the frame, with
  `ESR_EL1` and `FAR_EL1`, restores the thread's registers and mask, and returns from
  `arch_run_box`. `FPCR`, `FPSR` and `TPIDR_EL0`, which a box sets at EL0 and of which the CPU has
  one each, are kept the same way: the kernel's values are saved on the way in and given back on
  the way out, so a box's rounding mode, flags or thread word never reach kernel code
  (`SharedRegisters`). So no Swift runs in exception context on the way out of a box, and the exception
  paths stay the two of the kernel's own.
- **Interrupts while a box runs.** The box's vector does not serve an interrupt: it leaves it
  pending. When `box_exit` restores the thread's mask, the CPU takes it again, now from EL1,
  through `interrupt_entry` and `kernelInterrupt` like any other; then `runBox` returns
  `interrupt`, and the box's thread yields before it enters the box again. A box that never makes
  a call still gives way at every tick: boxes are preempted, the kernel is not.
- **Calls.** `svc #0` with the call's number in x8 and its arguments in x0 to x5; the result, or
  a negated `TrapError`, comes back in x0. `TrapCall` decodes the registers into a typed request,
  in `Support`, tested on the host. Today there are three calls, `write(handle, address, length)`,
  `exit(status)` and `growHeap(pages)`. A call runs on the box's thread in thread context, so it may block; the kernel
  does not. A program includes `Programs/include/Trap.h` for the numbers and, in C, an inline
  function per call; a host test (`TrapHeaderTests`) fails when the header and the Swift enums
  differ.
- **Starting and stopping.** A box starts with one word in x0: its parent's, or the program's own
  (`BundledProgram.argument`; the programs that attack the kernel get the address of its first
  page, which only `Arch` knows). `stop()` asks a box to end; it ends with `stopped` when it next
  leaves the CPU, within a tick, or at once from a console write that waits for room: the stop
  wakes that wait, and the write returns with what it wrote. A box records the ticks it started and ended at and how often an
  interrupt took the CPU from it.
- **Capabilities.** Each capability a box is handed when it is made becomes a slot the box holds,
  in the same table as typed domains' capabilities (`DomainRegistry`); handle `n` names the slot of
  the `n`-th, from 1, and there is no other way to name anything. A write looks the slot up for the
  box, so a slot that closed answers `badHandle`; the box's end closes all its slots. The one kind
  today is a console endpoint: a `ConsoleChannel`, a bounded buffer the box's thread fills and the
  console's owner drains, each line under the channel's name. A full channel makes the box's
  thread wait. A drain or stop wakes all waiting writers to recheck the buffer and their own stop
  requests under the kernel lock. A single wake could strand another writer with room to write,
  or wake the wrong writer when one stops. `ConsoleChannelState` (`Support/Console`) holds the bytes
  and the waiting writers and says whom to wake. The kernel reads the bytes as a `Span<UInt8>` over its own map of the box's frames,
  which cannot outlive the call.
- **A box's memory, read by the kernel.** The kernel never dereferences a box's address. It
  looks the range up in the box's own record of what it mapped (`BoxMappings`), takes the page
  frames behind it, and reads them through its own map of RAM (`MappedBytes`), whichever tree is
  active. A range that is not all mapped, or not writable for a write into the box, is refused
  with `badAddress`.
- **A fault ends the box, not the kernel.** `BoxException` decodes the syndrome: a call, or a
  `BoxFault` with what the box did and where, which its maker reports.
- **What the boot shows** (`Core/Boot/DomainDemonstration.swift`, `TwinDemonstration.swift`,
  `BoxTurnoverDemonstration.swift`, `SharedRegisterDemonstration.swift`). A C program writes its
  line; another grows its heap and is refused past its budget and past its stack; one whose heap
  starts on the last page before a table line asks for its whole budget and then a page less each
  time, and gets the most the budget holds with the table, from the heap's end as it was; a C
  program on the C library prints 642 characters on one line, more than its console channel holds,
  and they arrive as one line; a box sets its rounding mode, flags and thread word and keeps them
  through calls and ticks while its parent finds the kernel's own unchanged; a program whose code
  is writable never starts. Boxes that store to and branch into the kernel's first page, run their
  own stack and run an undefined instruction each end with that fault; the sandbox's
  requests for a handle it was never given, kernel memory, a buffer past its end and a call that
  does not exist are each refused; a box that never calls is stopped by its parent, who could only
  wake because the box gave way; two boxes run the same program at once, each keeping a word of its
  own at the same address through rounds in which the other runs; and 300 boxes, more than there
  are identifiers, run in turn, each finding zeroed the pages the one before it dirtied, and leave
  the kernel's frames, heap, thread stacks and identifiers as they were.
- **The end.** On the box's thread, after its last run: `TTBR0_EL1` back to the kernel's tree
  (`arch_kernel_translation_table`, identifier zero), `TLBI ASIDE1IS` for the box's identifier,
  then the frames and the identifier go back, and its channels close.
- **Programs.** `Programs/` holds what boxes run, built apart from the kernel with the same
  toolchain: one ELF executable per assembly or C file, linked at the start of a box's region by
  `Programs/box.ld`, which gives code, constants and data pages of their own and so a segment
  each. C is compiled freestanding, with no library: `Programs/runtime/start.c` is `_start`, which
  calls `main` with the box's word and exits with its result; the kernel has already set the stack
  and zeroed `.bss`. The Makefile's `BUNDLED_PROGRAMS` lists the programs the kernel carries, in
  the order of `BundledProgram`'s cases, which a host test compares (`BundleListTests`, which also
  finds every source listed); the build makes each image from it, fails for a name with no source
  even when an old image is left, and writes the list as `bundled-programs.h`, from which
  `Box/bundle.S` makes the labels around each image's bytes (`.incbin`) and the table the kernel
  reads, whose length is checked against the cases. `heapedge` adds one section to the layout
  with a script of its own, `Programs/heapedge.ld`.
- **The C library.** The programs in `Programs/standard/` are compiled against picolibc and
  linked with it and with its port, `Programs/libc/`: everything picolibc asks of an operating
  system, over the trap interface. `start.c` is `_start`, which runs the constructors, then `main`,
  then `exit`; `system.c` gives `sbrk`, the program break `malloc` moves, over `growHeap`, and
  `_exit`; `console.c` gives `stdin`, `stdout` and `stderr`, one stream whose characters gather in a
  buffer of 1 KiB and go to the console handle in one `write` per line. `box.ld` lays out the lists
  of constructors and destructors under the names picolibc reads (its exit handlers run from the
  last entry), and the programs are linked with `-z norelro`, so that those lists and the table of
  weak symbols' addresses share the data segment. A function picolibc needs and the port lacks
  fails the link, by name.

## Typed domains

A typed domain is a Swift module that runs in the kernel's address space, kept apart by the
compiler instead of the MMU (VISION, principle 3). `Kernel/Core/Domains/TypedDomain.swift` is the
domain as the kernel sees it; `Kernel/someOS` is all a domain sees of the kernel; `Domains/` holds
the domains.

- **What a domain is built from.** A domain imports `someOS` and nothing else. `someOS` re-exports
  `_Concurrency`, and gives `DomainProgram`, which the domain's entry type conforms to
  (`static func run(_ grant: borrowing Grant) async`), and its capabilities. A capability is a
  `~Copyable, Sendable` struct that holds a slot number, made by a `package` initializer: a domain is
  built without the kernel's package name, so it cannot make one, nor reach `KernelLink`, the
  package-only way from a capability's operation to the kernel's services. The compiler checks the
  rest with the kernel's flags: strict memory safety as an error, and Swift 6's checks of shared
  state, which refuse a global or static `var`.
- **The domain rules.** What the compiler would allow when written, a domain may not write.
  `Tools/check-domain.sh` refuses, before the compiler runs: the word `unsafe` in any form,
  `nonisolated(unsafe)` included; every attribute but a few safe ones (`@unchecked`,
  `@preconcurrency`, `@_silgen_name`, `@c`, global actors…); an import of anything but `someOS`; a
  global or static `let` whose value is not a literal, which would run code at an unknown first
  use. It reads the text for the word and the imports, and the compiler's parse
  (`swiftc -frontend -dump-parse`) for attributes and constants. `Tests/Build/Rejected/Domain/` has a
  source for each rule and for the compiler's own refusals; `Tests/Build/Accepted/Domain/` must
  build.
- **Its thread and its arena.** `TypedDomain.start` spawns a kernel thread that makes the domain's
  arena, a `Heap` over one run of as many page frames as its program asks for
  (`DomainProgram.heapPageCount`, 64 unless it says; `KernelHeap.makeArena`), registers the domain in
  `DomainRegistry`, and starts the first task. Its own code (`OwnCode`) runs while the thread's
  heap word names the arena and its depth word is zero: thread-local words, so the allocation
  hook, the acting holder and the fault path read them without touching an object. There the
  allocation hook takes the block from the arena, and `free` gives an arena's own block back to it
  with no kernel entry; any other `free` is kernel code, which finds the arena that holds a pointer
  by its address. Every kernel entry a domain can reach (a capability's service, the job hook, a
  free of a kernel block) runs in `TypedDomain.asKernel`, which raises the depth, so what the
  kernel makes meanwhile comes from its own heap and a fault in it stops the kernel.
- **Its two stacks.** The thread's stack is the kernel's; each life also takes a second stack of
  the same size from the thread-stack region, and the domain's own code runs on it, through
  `SP_EL0` (`SPSel` 0). An exception selects `SP_EL1` by itself, and `asKernel` switches to it
  before it raises the depth, through `arch_call_closure_on_kernel_stack` (`Threads/abandon.S`):
  so however deep the own code goes, the kernel's frames are on a stack it cannot have filled, and
  a domain that recurses to its guard and then calls the kernel, or takes a tick, faults alone.
  The interrupt frame keeps `SP_EL0`, which every return through it restores: a preempted thread
  comes back after other domains moved it. The trampoline puts back what it left too, so `SP_EL0`
  is not part of a context switch. The first
  task's grant stays with the kernel, in a kernel heap block; the task holds a `LentGrant.Lease`,
  a pointer, so it counts no reference to anything of the kernel's.
- **Its jobs.** The runtime enqueues every job through `KernelExecutor.enqueue`. A job is a pointer to
  its task, or an actor's turn to the actor, which the domain made in its arena; so the executor
  gives a job whose address lies in an arena to that domain's queue, and the domain's thread runs it
  on the domain's executor. Child tasks, unstructured tasks and actors all follow without an
  executor preference.
- **Its faults.** Each job runs as abandonable code: `arch_run_abandonable` (`Threads/abandon.S`)
  pushes a resume frame of the callee-saved registers, the interrupt masks and the depth on the
  kernel stack, puts its SP in the thread's resume word, selects `SP_EL0` at the top of the own
  stack, and calls the job's C entry with a pointer to two unowned words, the job and its executor.
  When the domain's own code fails a run-time check (`brk #1`) or overflows its own stack,
  `kernelFault` records a `DomainFault`, leaves the exception's handling, and `arch_abandon` selects
  `SP_EL1`, loads the resume frame's SP and returns from it, clearing the fault path's flag and
  restoring the masks; when its arena is full, the allocation hook does the same from thread
  context. The frames above are never returned from, so none may hold a counted reference: the arena
  is reached through the thread's word, unretained, and the job and the grant as uncounted words.
  The thread then ends the domain as below, and `join` says, for example, `stopped by a fault: a
  run-time check failed at 0x…`. Its runtime state still names the faulted task, but the thread runs
  no task again. A fault anywhere else, in kernel code a domain called included, stops the kernel as
  before: the kernel contains only a fault that came through vector 0, from code on `SP_EL0`
  (`Fault.isFromOwnCode`), and only while the thread's words say own code runs; a fault on `SP_EL1`
  is the kernel's, whatever the words say.
- **No switch in own code.** `Scheduler.requireMaySwitch()` panics while own code runs: own code
  leaves its thread only when a tick preempts it, through `kernelPreempted`, at the kernel's depth.
- **Preemption.** `kernelInterrupt` returns whether to preempt: a tick, while the interrupted
  thread runs a domain's own code inside a job (`OwnCode.isPreemptible`: the heap word set, the
  depth 0, a resume point). `interrupt_entry` then leaves the interrupt frame where it is and
  returns, with every class masked, to `arch_preempted` (`Exceptions/Vectors.S`) instead of to the
  interrupted instruction: the exception is over, and the thread is in its own context below the
  frame, on its kernel stack. `arch_preempted` calls `kernelPreempted`, which raises the depth, unmasks, and calls
  `Scheduler.yield()` as kernel code; back on the CPU, it masks, lowers the depth and returns, and
  `arch_preempted` restores the frame and returns to the instruction. Kernel code is never
  preempted, so nothing the kernel keeps by hand changes; a domain's arena changes run as kernel
  code under the arena's own lock, as another core's kernel code may free into the same arena
  (Cores, item 10). A channel wait
  may be preempted between finding the channel full or empty and registering, so the registration
  checks again and wakes the task at once when the channel changed (`ChannelState.waitToSend`).
- **Stop.** `TypedDomain.stop()` asks the domain to stop, for good: its thread looks between jobs,
  after every preemption (where it abandons the running job as a fault does), and in a console
  write that waits for room (`ConsoleChannel.write(_:stoppingWhen:)`). The domain then ends
  `stopped by its parent`.
- **No stack free.** A domain whose thread, own-code stack or arena cannot be made ends
  `not started: …`, with the reason, and gives back what it took (`Scheduler.spawnIfStackFree`,
  `KernelHeap.makeThreadStack`); a supervisor with no stack for its own thread ends its domain
  unstarted (`TypedDomain.endUnstarted(for:)`). `make test-stack-starvation` holds every stack the
  kernel can make and starts three such domains.
- **Restart and supervision.** `startRestartable` snapshots the slots the domain holds, its grant's,
  as lent: every life's end closes all its other slots but spares these (`SlotTable.closeAll(heldBy:
  sparing:)`), and `restart()` starts a new life, on a new thread and arena, lent the same grant.
  `dismiss()` closes the lent slots and lets the grant go. A `Supervisor` watches one domain from a
  kernel thread: it restarts it after a fault while its `RestartBudget` (`Support/Supervision`, 3
  restarts within 100 ticks) allows, and otherwise, or after a finish or a stop, dismisses it:
  `SupervisionState`, beside the budget, gives that one answer after every life. A
  driver is supervised on a fresh grant instead (`start(_:grantingEachLife:)`, invariant 25): each
  life is a new `TypedDomain` of the same name, started plainly, so its end closes every slot it
  held, a device's included, and the supervisor calls the composition root's closure for the next
  life's grant only after that; there is nothing lent to dismiss. After a stop no life starts; one
  that comes while the next life's grant is made ends that life before its first job. It
  counts the lives and keeps the endings of the last four only, so a domain that faults now and then
  for ever does not grow the kernel's heap. Messages queued in a lent channel are held by the
  kernel, so the next life receives them; a reply sender the dead life had received closes with it,
  and the asker sees `.closed`.
- **Its end.** The domain has finished when its first task returns, or a fault or a stop has ended
  one of its jobs, or a stop came between them. Its thread drops the jobs left
  and refuses, and counts, any that reach it later; drops its waiting tasks from every channel it
  holds a slot of, so that none is woken into a freed arena; closes every slot it held; leaves the
  registry; gives the arena's frames back whole with whatever it still held (`Heap.end`, which reads
  only the region's header, never written after the region is added, so a job abandoned in the
  middle of an allocation cannot mislead it); and ends. `join` says `finished`, the fault, or
  `stopped by its parent`. A restartable domain's end spares its lent slots.
- **Slots.** A capability (`Console`, `Sender`, `Receiver`) holds a slot name, an index and a
  generation. The slot, in `DomainRegistry`'s one `SlotTable` (`Support/Exchange`), records what it
  reaches and who holds it: a domain, by its holder number, or the kernel. Every operation reads who
  acts first (`TypedDomain.actingHolder`: the domain whose own code runs, else the kernel) and finds
  only that holder's slots, so a name a domain read from another is worthless to it. Closing a slot
  moves its generation on, so a stale name finds nothing. A capability closes its slot in its
  `deinit`. A slot is charged to whoever minted it, apart from who holds it, until it closes: a
  domain is charged at most 64 slots of its own making, those it sent away inside messages and those
  its peers hold included, so it cannot make the kernel hold channels for it without bound; the
  kernel mints a grant's past that, charged to itself (`SlotTable.count(chargedTo:)`).
- **The services.** `DomainServices.install()` runs once at boot, before any capability exists:
  dropping a capability calls the services, the kernel's own capabilities' included.
- **Channels.** `makeChannel(of:capacity:)` gives a `Pair` of a `Sender` and a `Receiver` of one
  message type. Only a `Transferable` message travels: plain data (`BitwiseCopyable`), the
  capabilities, `Pair`s and optionals of them, and a protocol's messages. Its witness, which only
  the kernel's package can make, names the slots a message carries, so a message type that holds a
  reference into the sender's heap does not conform.
  `send` consumes the message: `someOS` names its slots and keeps the message in the task's frame,
  as a value, while the channel is full; the kernel calls back to box it, on the kernel heap, only
  once the channel has room and a receiver (`ChannelState.sendReadiness`), and its `Channel` queues
  the box with its slots, which pass from the sender to the kernel. `receive` passes them on to the
  receiver, and the kernel calls back to move the message out of its box into the receiving task's
  frame and lets the box go, as kernel code. So no domain's frame ever holds a box, and a domain's
  end, which frees its frames unreleased, leaks none. A capability sent is gone from the sender,
  which the compiler checks (`used after consume`). Below `someOS` nothing is generic: the channel
  holds `AnyObject` boxes and checks the message type by a token, and `Receiver` casts with
  `unsafeDowncast`, since a cast to a generic class crashes the compiler today.
- **Waits.** A full channel's sender and an empty one's receiver suspend their task, not the thread:
  the continuation goes to the channel as a `TaskWaker`, and the job it resumes is routed to the
  domain by its address. A send wakes every waiting receiver, and a receive every waiting sender,
  first to wait first; each tries again and waits again if another took its turn. Waking one would
  strand the others when the one woken is cancelled or its domain ends before it tries. A task's
  cancellation removes its waiter and the wait throws `cancelled`. Closing every sender ends a
  receiver's wait with `closed`; closing the receiver ends the senders' and closes the slots of the
  messages it never took.
- **Its console.** `Console.write` reaches `DomainServices` with the slot name; the line goes
  through the slot's console channel as a box's does, and a closed slot writes nothing. A console
  channel counts its slots, a capability handed on included, and closes when the last closes. The
  kernel reads several console channels with one reader (`ConsoleChannel.drain(_:into:lineStart:)`,
  channels that share one readiness event): it shows whole lines as they come from any of them, so a
  domain that waits for another never waits for its own console to be read. A line longer than a
  channel's buffer is shown in parts as they come; another channel's line may come between them,
  after the reader ends the part's line. A single reader drains the channels, allowing writers to wait
  when their buffers fill.

## Device registers

- **`MMIORegion`** is the right to touch one device's registers: a range of physical addresses
  that cannot be copied. A driver consumes it, so two drivers cannot own one device.
- **`Register<Value>`** is one 32-bit register that can only be loaded and stored. Its two
  methods and the byte accessors on `MMIORegion` in the same file handle device register
  accesses in Drivers. Input configuration requires byte writes to `select` and `subsel`,
  preserving the adjacent read-only size field. Each access checks its bounds. Only an
  `MMIORegion` makes a register, after checking that it lies inside the region and is aligned.
  Its factory shares `Register.swift` with the file-private initializer. Even a driver in the
  same module cannot call that initializer from another file.
- **`ReadOnlyRegister` and `WriteOnlyRegister`** wrap a `Register` and offer only `load` or only
  `store`, for registers whose reads or writes have side effects (the GIC's `GICC_IAR` and
  `GICC_EOIR`). Storing to a read-only register does not compile.
- **`RegisterValue`** gives a register's bits their meaning. Each register of a driver has its
  own type, so storing one register's bits into another does not compile.
- **A driver holds offsets and bits, never an address.** The early console's address is in
  `Kernel/Platforms/QEMUVirt/Platform.swift`, and `EarlyConsole.swift` is the only file that makes
  a register window from it.

## Driver domains

A device's driver can be a typed domain: it holds capabilities over the device's registers and its
interrupt line, and the compiler checks it as any domain. The clock (`Domains/Clock`) drives the
PL031 so.

1. **Claimed at boot.** The composition root claims the device in `discoverMachine`, before the
   heap takes the memory: `DomainDevice` (`Kernel/Drivers/DomainDevices/`) claims the node by its
   `compatible` name, maps its first register window and takes its first interrupt line with its
   trigger. The window stays in `Drivers` as a `RegisterWindow`; `Core` sees its addresses only.
2. **The line adopted.** `DeviceLine` (`Kernel/Core/Devices/`) adopts the line in thread context
   (`InterruptPath.adopt`): the GIC routes it, disabled, with its trigger, the kernel's priority and
   the boot core as its one target (`GICv2.configureShared`, IHI 0048B.b 4.3.12 and 4.3.13), and
   its bit goes into the handler's set of adopted lines. Only shared interrupts 0 to 63 have a bit.
3. **Capabilities.** `DomainServices.mintRegisters` and `mintInterrupt` give the domain
   `DeviceRegisters` and `DeviceInterrupt` (`Kernel/someOS`), each a slot in the registry
   (`.registers`, `.interrupt`). `DeviceRegisters.load(at:)` and `store(_:at:)` check the offset
   (inside the window, 4-aligned) and make the volatile access themselves, in `someOS`, with no
   kernel entry; a bad offset is a failed check in the domain's own code, which ends it alone.
4. **An interrupt, delivered.** `next()` arms an idle line, then takes the interrupt or waits for it
   as a channel wait (`WaitSide.interrupt`). Cancellation removes the waiter. A retry reuses an
   outstanding arming or takes an already delivered interrupt with the line still disabled.
   `DeviceLineState` tracks these three states and the waiting tasks under the kernel lock. The handler disables the
   line, sets its bit in the pending set and completes it, and returns "preempt", as a tick does.
   At the next switch on any core, `DeviceLine.deliverPending()` takes the set, beside
   `KernelClock.wakeDue`, and an armed line is marked fired and wakes its waiters. A level line the
   device still holds is taken again only when the driver's next `next()` enables it.
5. **Ends.** A domain's end forgets its waiting tasks on the line and disables it
   (`SlotContent.holderEnded`), on a slot lent to the next life too; closing the slot does the same
   and wakes the waiters. An interrupt that comes for a line nobody armed is dropped. The driver
   reads its device after every wake, since a wake may be for a cause it served already.
6. **The proof.** `ClockDemonstration` starts the clock twice with one grant. The first life sets
   an alarm and faults while it waits; the kernel checks that the line came back at rest (disabled
   at the GIC, nobody waiting) before the second life, which wakes at the alarm the first left and
   then at its own; after it, the line is at rest again and every slot is closed.

## Page buffers

What a driver moves (a disk's blocks, a network's packets, a screen's pixels) is pages of memory
that pass from domain to domain without being copied.

1. **The frames.** A buffer is a run of page frames from the memory the kernel heap owns
   (`KernelHeap.takeBufferPages`), zeroed when taken, and reached at their own addresses, where
   all RAM is mapped. `BufferFrames` (`Kernel/Core/Memory/`) holds the run; its slot is
   `.buffer`. The frames never move: sending the buffer moves its slot, as for any capability.
2. **Who pays.** A domain takes pages only from a `PageAllowance` in its grant, whose kernel side
   is a `PageAccount` counting with `PageQuota` (`Support`, tested on the host). Every buffer
   taken from it counts against it until the buffer's slot closes, wherever the buffer went: when
   its last holder drops it, ends with it, or ends with it queued in a channel nobody reads. Then
   the frames go back to the kernel heap and the pages to the account. There is no other way for a
   domain to take pages.
3. **The bytes.** `PageBuffer.withBytes` and `withMutableBytes` (`Kernel/someOS`) lend a `Span`
   or a `MutableSpan` over the pages to a closure. The span cannot leave the closure (it is not
   `Escapable`), and the buffer cannot move while it is borrowed, so no reference to the bytes
   outlives the buffer's holding them: `Tests/Build/Rejected/Domain/KeepsBufferBytes.swift` and
   `UsesSentBuffer.swift` do not compile. A span returned from a getter would need the experimental
   `Lifetimes` feature; the closures need nothing.
4. **The proof.** `BufferDemonstration` grants the filler and the checker an allowance each and
   the channels between them. They pass one 16 KiB buffer 100 times, each checking every byte the
   other wrote; the filler then gives it to the kernel, which finds the same `BufferFrames` it
   made for the filler's first take. The filler is refused past its allowance and gets dropped
   pages back zeroed, then ends with a buffer queued in a channel nobody reads; the checker faults
   holding a page. Every buffer frame and every slot is back after both.

## Virtio devices

A device that writes memory on its own (DMA) writes wherever it is told. So the kernel keeps
everything that tells it where: a driver domain gives the device page buffers, and never names an
address. The entropy domain (`Domains/Entropy`) drives QEMU's virtio entropy device so.

1. **Found at boot, in one pass.** QEMU's `virt` describes 32 virtio MMIO slots alike, empty or
   not, so `VirtioInventory` (`Kernel/Drivers/Virtio/`) claims every one, maps each window and
   reads its `MagicValue`, `Version` and `DeviceID` (virtio 1.3, 4.2.3.1.1). It keeps the first
   modern (version 2) entropy, block and GPU devices with their interrupt lines.
   The firmware profile also retains the first [keyboard](#keyboard-input).
   Each retained device is a `VirtioDomainDevice`. Other slots remain claimed and idle.
   No search for one device can lose another's slot, whatever order QEMU's `-device` flags put
   them in. `VirtioDiscovery` (`Kernel/Core/Boot/`) writes the virtio line, where each sits.
   QEMU speaks the legacy transport unless the machine flags say
   `-global virtio-mmio.force-legacy=false`.
2. **The transport is the kernel's.** `VirtioPort` (`Kernel/Core/Devices/`) keeps the
   `VirtioTransport`, a page for the queue's rings and the device's line, adopted as a
   `DeviceLine`. It sets the device up (`VirtioTransport.bringUp`, virtio 1.3, 3.1.1 and 4.2.3.2):
   reset, `ACKNOWLEDGE`, `DRIVER`, the features the device offers of those its type lists
   (`VirtioDeviceType.acceptedFeatures`: `VIRTIO_F_VERSION_1` always, required; the block
   device's read-only and flush bits too), `FEATURES_OK` checked, then queue 0 selected, checked,
   sized and cleared over the page, and finally `DRIVER_OK`. The port keeps the features agreed.
   The transport returns a new `SplitQueue` for each setup, and the queue writes the split rings
   (virtio 1.3, 2.7): each request a chain of descriptors (`VIRTQ_DESC_F_NEXT`), at fixed offsets
   in the page, with a `DMB ISH` before the ring's `idx` and before the notification;
   `VirtqueueIndices` (`Support`, tested on the host) does the arithmetic: the free descriptors,
   which chain each head heads, and the two 16-bit indices that wrap.
3. **The capability.** The domain holds a `VirtioDevice` (`Kernel/someOS`, slot `.virtio`) and
   builds each request as a chain. `VirtioChain` consumes `PageBuffer`s (`add`, which ends the
   buffer without closing its slot: `PageBuffer` is `@frozen` for that `discard`) and takes the
   segments the device reads; `thenDeviceWrites()` consumes it into a `VirtioWritableChain`, which
   takes the segments the device writes and has no way to add one it reads, so the framing rule
   of virtio 1.3, 2.7.4.2 holds by type. A segment is a byte range of one of the request's
   buffers, so one page can carry a header the device reads and a status it writes. `submit`
   consumes the chain: the kernel checks the layout against its own record of each buffer
   (`ChainLayout`, `Support`, tested on the host: at most 4 buffers and 8 segments, each inside
   its buffer, no device-writable segment overlapping another, every buffer used), writes a
   descriptor for each segment, moves the buffers' slots to itself and marks their frames in
   flight, then notifies the device; the domain gets a `VirtioRequest`. `completion()` consumes the
   request and returns a `UsedChain`, from which the domain takes each buffer back by the
   `ChainBuffer` that named it, and how many bytes the device wrote: the kernel serves the device
   (takes the line's interrupt, acknowledges its causes, reads the used ring), and when the
   request is not done, arms the line and the task waits on it, as for `DeviceInterrupt.next()`.
   The domain brings the memory the buffers' places are written to: an array the kernel made would
   stay in the kernel's heap when the domain ends holding it.
   A chain dropped unsent, and a buffer of a `UsedChain` not taken, close their slots.
   The domain reads its device's configuration through the kernel:
   `configuration(at:as:)` of `UInt32` or `UInt64` asks for a field at an offset into it, which
   the kernel checks against the slot's window and reads 32 bits at a time, aligned (virtio 1.3,
   4.2.2.2), between two reads of `ConfigGeneration`, again until the two agree (2.5.1), so a
   64-bit field is never half old. `features()` gives the features agreed at setup
   (`NegotiatedFeatures`), whose bits the domain names for its device's type.
   A buffer the device reads long after the request that named it, a GPU's backing, is attached:
   `attach` consumes a `PageBuffer` and returns an `AttachedBuffer`, which the domain keeps and
   draws into, its slot still the buffer's, its frames marked in flight and recorded with the
   port (`BufferFrames.attachment`). A request names it only by
   `deviceReadsMemoryEntries(of:)`: the kernel checks the attachment is the caller's and this
   device's, and the queue writes a `virtio_gpu_mem_entry` (`le64 addr, le32 length, le32
   padding`, virtio 1.3, 5.7.6.8) for the buffer's one run of frames into its own page, in the last
   KiB, at the place of the descriptor that gives it; the descriptor stays the device's until the
   request returns, so the entry does too. No domain writes the address, and no domain learns it.
4. **Ends.** Closing the `VirtioDevice` slot (the domain dropped it or ended) resets the device,
   writing zero to `Status` and reading it back, and only then closes the slots of the buffers it
   still holds, returned or not; `BufferFrames.release` traps for frames still in flight
   (invariant 24). An attached buffer's slot that closes while the device is live leaves its
   frames with the port (`letGo`), which gives them back at the device's reset; once reset, at
   once. The reset also ends the attachment of every attached buffer whose slot is still open,
   sent away or held by another domain: the buffer stays its holder's, no longer in flight, and no
   request can name it. When a domain ends, its device slots close before its other slots, so an
   attached buffer that closes with it goes back at once. A driver is therefore never restarted on its old grant: it would keep the
   device and its requests, with no `VirtioRequest` left to collect them, and their pages would
   still count against its allowance. Its supervisor starts each life on a fresh grant
   (invariant 25), minted over the same port once the last life's slots have closed, so the next
   life finds the device reset and its allowance whole.
5. **The proof.** `EntropyDemonstration` runs one entropy domain under a supervisor, on a fresh
   grant for each life, with a one-page allowance. The first life submits its page and faults
   before it collects it. The closure that makes the second life's grant checks that the kernel
   took the page back from a reset device and the allowance is whole. The second life has the
   device fill its page three times, each as a chain of the page's two halves, checking each fill (the whole page written, not all zeros, a
   hash different from the fill before), waiting for the device's interrupt: the machine flags
   slow the device to a page every 10 ms, so the domain asks before the device is done. Each life
   writes to a console channel of its own, since a channel closes with its writer. After both,
   the kernel checks the port is quiet and drops it. The disk and the display follow (see "The
   disk" and "The display"). After all three, `DriverDemonstration` compares the buffer page count with the count before the ports
   took their ring pages. Every adopted line must be at rest and every slot back.

## The disk

The disk domain (`Domains/Disk`) drives the virtio block device and serves its clients over a
channel of `BlockRequest`s (`Protocols/Block`); the scribe (`Domains/Scribe`) is its client.

1. **What the disk is.** At its start the disk domain reads `capacity`, the configuration's first
   field, 64 bits, in 512-byte sectors, and the agreed features: `VIRTIO_BLK_F_RO`, which makes it
   refuse writes, and `VIRTIO_BLK_F_FLUSH`, without which nothing makes an answered write durable
   (virtio 1.3, 5.2.3 to 5.2.6.2). It tells a client that asks (`BlockGeometry`).
2. **A request is a chain.** `VirtioBlockRequest.perform` writes the 16-byte header, `le32 type`,
   `le32 reserved`, `le64 sector`, at the start of a page of its own, and `0xff` at byte 16, where
   the device writes the status; then it builds the chain: the header, which the device reads; the
   data, which it reads for a write and writes for a read; and byte 16 of the header's page, which
   it writes last (5.2.6). The domain writes the command and the sector, the kernel only where the
   pages are. The status maps to a `BlockResult`: `OK` to done, `UNSUPP` to unsupported, `IOERR`
   and a status the device never wrote to a device error. The status is read only when the device
   says it wrote the data of a read and the status (`UsedChain.writtenByteCount`): a device may
   say less than it wrote, and the driver may trust only what it says (virtio 1.3, 2.7.8.2), so a
   shorter answer makes the request unavailable.
3. **The protocol.** A `BlockRequest` is an operation, measure, read, write or flush, a sector, an
   optional `PageBuffer` and the `Sender<BlockReply>` to answer on; a `BlockReply` is a `BlockResult`,
   the buffer back, and for a measure the disk's `BlockGeometry`, which takes no request of the device. The client's buffer goes into the chain and back to the client in the answer, never
   copied. The disk refuses a request before its device sees it when the buffer is missing or not
   a whole number of sectors, when the sectors reach past the end, when it writes a read-only disk, or
   when it asks for a flush the device does not have. It serves until its receiver finds the channel closed: the last client let go. A client
   makes an answer channel for each request and sends its only sender in the request: a disk that
   ends, or drops the request, without answering closes that channel, so the client's wait ends
   with `.closed` instead of never. Whether a write it never had an answer for was done is not
   known; the client does not try it again.
4. **The proof.** `DiskDemonstration` starts both over the block device's port, with a two-page
   allowance for the disk and sixteen for the scribe. The disk asks the kernel for a configuration
   field outside its window, which the kernel refuses; prints the size; and asks the device for the
   sector past the end, which the device must fail, so a disk that ignored the status would show.
   The scribe reads 64 KiB the host wrote at the start of the disk, checks every byte, writes its
   own 64 KiB at 512 KiB, has them flushed, asks how large the disk is, and then for a read past its
   end, which the disk refuses. `test-boot` gives the block device a fresh image of 4 MiB from
   `Tools/disk-image.py`, and `make run` the one its last run left, made when there is none: 1 GiB, or
   `DISK_SIZE`, in a sparse file. Each creator prepares a separate file beside the image. The
   `keep` command publishes it with a hard link, so a concurrent launch that finds the name taken
   checks the existing image's size and leaves its bytes alone. After the boot, test-boot checks that its first mebibyte holds the
   host's bytes and the scribe's, and zeros elsewhere. The rest of a disk, whatever its size, is the
   storage domain's. The other boots keep the null disk of
   `QEMU_MACHINE_FLAGS`, so their scribe finds other bytes and says so. A kernel built with
   `SELFTEST_DISK_DEPARTURES` then runs three more rounds whose disk leaves on purpose around the
   scribe's write (`DiskDeparture`): before receiving it, with it received, and with it served on
   the device; each time the scribe ends with a line, the device is reset and every page is back.

## The store's format

`Libraries/StoreFormat` says how a store lies on blocks of 4 KiB, and does everything with it that
needs no disk of its own; the storage domain, below, gives it one. Its medium is a protocol,
`StoreMedium`: read, write and flush. Its engine, `StoreEngine`, keeps a store of 1 MiB to 2^48 blocks, and
opens one by reading at most eleven blocks, whatever its size.

**An object** is a header, its links to other objects and a payload, in at most 16 whole blocks. Its name
is the SHA-256 of those bytes (`Digest`), so an object never changes: a new version is a new object. The
header names the payload's type and version (`Schema`), and a type writes and reads its own payload
(`StoredValue`). What a client gives is checked and hashed once, as a `ClientObject`.

1. **The layout** (`StoreLayout`) follows from the number of blocks alone. The superblocks and the
   allocation maps have places of their own at both ends of the store, each in three slots and two
   copies. Between them lies the pool, where all objects are, after two bitmaps kept for a collector.
2. **An allocation map** has a bit for each block of a zone of 126 MiB, and a map above has an entry
   for each of 100 under it, with its digest and its free blocks (`BlockMap`). Finding a free block
   reads one path of maps. A zone nothing was stored in has no map written, so a large disk is
   formatted as fast as a small one.
3. **A link** is an object's digest and where it lies (`StoredLink`), so the store needs no index of
   its objects. On the disk the addresses follow the object, under a seal (`ObjectSeal`) that also
   says where the object itself lies; the digest covers the value alone, and no address reaches a
   client. The store's own objects have two copies, a client's has one.
   An object lies in one run of blocks. When none so long is found, it lies in up to 16 pieces, and the link
   names a list of them, a block in two copies (`FragmentDescriptor`). Blocks free in small holes are so as good
   as any. The search looks at no more than 8 zones (`BlockMap.takeRuns`), takes all pieces from the last of
   them, and goes on from there for the next object, so it finds longer runs further on, and a put costs a few
   reads on a disk of any size.
4. **Entries, collections and histories** are B+ trees of one-block nodes (`StoredTree`). A change
   writes a path of new nodes and shares the rest with the tree before. Replacing one entry writes
   15 blocks in a store of 3 MiB and 35 in one of 1 TiB with trees of four levels.
   A value larger than an object (`LargeValue`) is a length and such a tree of its pieces, each an object of
   65,424 bytes but the last. Writing a run of bytes writes the one or two pieces it lies in, a path of the
   tree and, once, at the commit, the object that names the tree. In a value of 1 GiB that is 24 blocks,
   beside the commit's own. The value before is left whole, so a write that fails changes nothing. Cutting off
   the end costs one path, however much goes (`StoredTree.ending`).
5. **A publication** (`Publication`) is what a commit ends in: its objects and maps are written where
   nothing refers to them, then a flush, both copies of the superblock, and a flush. A loss of power
   leaves the store before or the one after, each with everything it reaches. A superblock names the current state and the one before the last commit, and the
   histories apart from both, so that letting old revisions go changes neither state.
   `StoreEngine.commit` publishes a new state; `checkpoint` and `removeRevisions` publish the same one.
6. **Opening** (`StoreOpening`) takes the newest whole publication, requires the one before it to fit,
   and checks every root before writing a missing superblock copy. After a repair it flushes and
   requires both copies of each protected publication on disk. A store is made only in an extent
   whose first block bears the mark of a new one (`FreshMark`), which says where the extent starts
   and how large it is. Both a new format and one resumed with its mark still present check the
   root and the allocation paths to its two copies before clearing the mark, each in both its copies: one
   that is not there is written again, and the disk is refused when it does not keep that either.

Nothing that the current publication or the one before it reaches is ever written over. A block becomes
free only by a cycle that walks over everything reached (`StoreEngine.startReclaiming`, then `reclaim`
once for each step, so that commits may come between any two). The storage domain runs one whenever it is
time to ("Making room" below). A cycle has four parts:

1. **Choosing** (`HistorySelection`). Of a collection's older revisions the last 15 stay, and then fewer
   the older they are (`AgeRule`): 35 of 100, 142 of a million. Of those, the newest of all collections
   first, as many stay as fit a fifth of the pool, or half of what would be free without them. A
   revision costs the blocks nothing else that stays needs; one that does not fit is passed over, and
   older ones are still tried, with a bound on the work in vain.
2. **Pruning** (`HistoryPruning`). The others leave the histories, up to 512 in one publication.
3. **Walking** (`RootWalk`, `StoreWalk`). First the same state is published again if the publication
   before leads to anything else. From there, and from what the open sessions pin (`Pins`), every link is
   followed. Two bits for each block say what was found (`BlockMarks`): in
   memory when they fit, or in the two bitmaps after the superblocks. At most 64 objects wait on the way
   down; one that has to leave is found again by its mark, so a chain of any length takes a few reads an
   object. Of an object in pieces both lists and every piece are marked, from the list; when neither copy of
   that is whole, the cycle ends and frees nothing. The pieces of a large value are marked from their tree, and
   none is read. A block taken meanwhile is marked as it is taken, before anything is written there.
4. **Sweeping** (`BlockMap.free`). What has no mark becomes free, up to 16 zones in one publication. It
   takes no block of the pool, so a full store can do it. An error before this frees nothing.

An ordinary change leaves two reserves of 98 blocks each (`StoreLayout`), and is refused where it would not,
with the number of blocks that have to be free for it, the two of a list of pieces among them. A commit that only removes may use the first of them,
and one that removes a single name the second too, when nothing else is left (`CommitRoom`). When there is no
room to keep the revision before it either, such a commit lets that go. So a full store still takes one.

`Tools/read-store.py` reads a store from the host, and shares no code with the library.

## The storage domain

Four typed domains keep a typed value across boots, each with only the right it needs. The author
(`Domains/Author`) may write two collections, its document's and its diary, and knows no disk; the
reader (`Domains/Reader`) may read the first; the storage domain (`Domains/Storage`) keeps the store
in its part of the disk and has no device; the disk domain drives the device and knows no store.
`Protocols/Store` is what a client imports. `StorageDemonstration` starts the two clients, after the
scribe's round, over the same port, on a `StorageRound`: the disk domain and the supervised storage
domain, which `StorageLimitsDemonstration`, `StorageSpaceDemonstration` and `LargeValuesDemonstration` use too.

The storage domain is told where on the disk its store starts, and takes everything from there to the
disk's end: the disk domain says how much that is, whether it can be written, and whether a write can be
made durable (`DiskExtent`). It opens the store it finds; it makes one only where the disk bears the mark
of a new one and its grant lets it (`StorageGrant.mayMakeStore`), as on the images that
`Tools/disk-image.py` makes. Whatever else it finds, it says why it opens nothing (`StorageRefusal`), writes
nothing and ends: `make test-unfit-disks` boots on ten such disks, and `make test-large-disk` on one of
1 TiB.

1. **What a client holds.** A `Store` is the right to one collection, to read it or also to write
   it: the kernel chose which when it made the channel, so the client never names a collection.
   `snapshot()`, `snapshot(revision:)` and `begin()` open sessions. A `Snapshot` reads one revision,
   which never changes, and may be sent to another domain. A `Transaction` collects changes nobody else sees;
   `commit()` consumes it and returns the snapshot of what it made, and one that is dropped is
   aborted. Each is a sender on a channel of its own, so dropping it is all an ending needs. A
   `Key<Value>` names an entry and its type; an `ObjectID<Value>` names one version of a value.
2. **What travels.** Every request carries the only sender of its own answer's channel. A value is
   encoded in the client, in pages of its own allowance, and those pages go to the storage domain,
   to the disk domain and to the device, and come back, never copied, but for an object in pieces, each of
   which goes through pages of the storage domain's. A read takes two requests:
   how many blocks the object has, then a buffer of that size.
3. **Who may see what.** A digest opens nothing. `SessionState` keeps the objects a session was
   shown (`KnownObjects`): under a name of its entries, as a link of one it read, or stored by it. It reads, names
   and links to those alone. Without the check of links a client could store an object that links to
   a digest it worked out, read it, and so be shown what it never reached. The right is the
   session's, not the client's: the author holds its diary by one right and is refused it through
   the other. All this is checked in the storage domain, which answers messages and trusts no
   client's library. A type whose name starts with `store.` is the store's own, and no client stores
   one.
4. **One at a time.** Each client and each session has a task on one actor, `StorageService`. An
   actor lets another task in wherever one waits, and a write or a commit waits for the disk, so
   `SharedStore` hands the engine itself to one task at a time. Tasks wait at a `Turnstile`: for a
   channel nobody sends on, whose closing wakes them.
5. **A collection has one transaction.** `begin()` beside an open one is refused, `.busy`. One whose
   client dropped it, or was cancelled in its commit, is not in the way: `begin()` waits until it
   is over. The storage domain knows it by `Receiver.isAbandoned`: no sender is left. So a client
   that never heard how its commit ended, `.outcomeUnknown(base:)`, learns it from the base of its
   next transaction.
6. **When a commit fails halfway,** nobody knows which root the disk holds (invariant 26). The
   storage domain leaves the request unanswered and ends; the next to open the store finds out.
7. **A life ends, and the next opens the store.** The storage domain is supervised on a fresh grant
   for each life, and keeps nothing a next life needs. The kernel's `StorageLives` holds what
   outlives it: a sender to the disk domain, of which each life gets a second
   (`DomainServices.duplicate(_:heldBy:)`), so the disk domain never finds its last client gone
   between two lives; and a `StoreRight` for each client's right, the channel on which its holder
   gets it at each life. What a life had queued at the disk domain stays queued, and is served before
   anything the next life asks, so an open never misses a superblock that was on its way. When the
   supervisor lets the domain go, the kernel drops both, the disk domain ends, and a client that waits
   finds no store.
8. **What the author does about it.** Its commit throws `.outcomeUnknown(base:)`. It waits for its
   right at the next life, begins a transaction, and compares its base: past the old one, the commit
   was done and is not repeated; otherwise it commits again. `StorageFault` names the four points at
   which a life can fault on purpose in its first commit: before the first flush and before the
   superblock the old root stands; with the first copy of the superblock on its way and before the
   answer, the new one. In the third the next life finds one copy, and writes the other.
9. **The proof.** The author finds its document's last edition and commits the next; the first life
   faults before its superblock, and the author commits again through the second. It reads the edition
   back, and sees none of it through the snapshot it opened before. It is refused a second
   transaction beside its first, drops that, cancels a commit on its way, and goes back to its first
   edition. `Tests/Boot/check-store.py`, over the host's own reader, then requires every object whole, and
   every revision of every boot with its edition, so a commit that was lost or done twice shows.
   `make test-store` does it over three boots on one image. `make test-storage-faults` runs three more rounds on one store, one for each
   other point of a commit.
10. **The reader.** It opens a snapshot by its own right, and is sent another by the author; both read
    the same document. A transaction is refused it, and so is every change it asks for message by
    message on a session that only reads (`HandmadeSession`), as a program without the protocol's
    library could; no refusal gives a buffer back. It knows what the author's diary says, works out the page's digest
    (`ObjectID(of:)`), and is refused the page. Then the author commits two revisions more and ends:
    both snapshots still show the old one, and the reader finds the next by its number. The reader shares no code with
    the author; they agree on the schema, which each object carries.
11. **The limits.** An object has at most 65,488 bytes and 512 links. The storage domain keeps 4
    sessions at once, shows each at most 256 objects, and lets a transaction change at most 512 names;
    a collection has as many entries as were added, and a store 512 collections. Each limit is an error
    its client gets, and never the storage domain's end. `make test-storage-limits` gives the hoarder
    (`Domains/Hoarder`) a store over the whole disk: it reaches each limit, fills four transactions on
    four collections at once, and commits them. That takes about 480 KiB of the storage domain's heap, and
    some 650 while it makes room on a disk that is short of it. At the end each of the 2,048 names stands for a
    large value that its transaction changed, whose pieces' tree the domain keeps from being freed: about 1
    MiB, while it makes room. A large disk adds the maps it keeps in memory, some 30 of 4 KiB at most, so the
    domain may take 2 MiB.
12. **History.** A collection keeps its older revisions or does not, as its client's right says
    (`StoreClient.keepsHistory`), and its first commit settles it: a right that says otherwise later may
    read it, and begins no transaction. The right to a collection is the right to all the revisions it
    keeps. `snapshot(revision:)` finds one in the tree of its history, and `revision(before:)` says which
    is the newest before another: a client does not count on every number being there. Revision 0 is the
    empty collection, and one that is not kept is an error, `.noSuchRevision`. The author's diary keeps no
    history. `restore(revision:)` in a transaction has
    its entries be an older revision's, and its commit makes them the next revision: nothing is
    undone, history only grows, and no object is written again. A transaction always starts from the
    newest revision, so one asked for on an older is refused. At the end of each boot the author
    goes back to revision 1; the next boot finds the first edition there, looks at the revision
    before, restores that and goes forward from it. A boot cut short before the way back left its
    last edition as the newest, and the author goes on from it.
13. **Making room.** One task of the domain's runs the cycles (`SharedStore.makeRoom`), and sleeps until there
    is one to run: when little room is left (`StoreEngine.needsReclaiming`), or when a client was refused for
    want of it and something changed since the last began (`Housekeeping`). It takes the engine as a
    session does, for one step. After a step, a session that waits comes before the next, so a client waits
    for one step at most: the reads of one object and of one list of pieces, or one publication.
14. **What a session keeps.** Everything a session can reach is under the entries it reads, or under those it
    was shown something in before, or was stored by it. `SessionHold` pins these, in the same turn of the
    engine that found or wrote them. Its end lets them go; when another task has the engine just then, that is
    done as the engine comes back. Pins are in memory alone: a life that ends takes them with it, and its
    clients' sessions are over as well.
15. **Waiting for room.** A client that is refused for want of room hears `.full` when making room would give
    none, and otherwise `.reclaiming` with a `SpaceTicket`. The ticket holds nothing and grants nothing: it
    says how many blocks have to be free, and how many the transaction had stored by then, which the client
    stores again when it starts over. `Store.waitForSpace` sends it back, and the answer comes when the cycle
    ends (`SpaceWaiter`), or at once when there is room. A client that waits is an entry in a
    list, not a task, so the storage domain goes on serving it. It waits for one whole cycle more when something changed during the
    first, and then hears `.full`: so nobody waits for ever, and a client that repeats what was refused
    comes to an end. When the storage domain ends, the channel closes, and the client asks the next life.
16. **The proof of that.** `make test-storage-space` gives the churner (`Domains/Churner`) a store of 4 MiB. In
    each of four rounds two of its tasks make 60 commits each beside a snapshot; then it fills the store,
    removes leaves there one by one under a snapshot, which must give no room, lets that go, which must, gives
    up one wait and is served during another. In three of the rounds the storage domain faults while it
    makes room: at the first step, at the 333rd, and while a client waits. The host then finds every commit
    once. `make test-storage-boots` boots the normal kernel 300 times on one image, and
    `make test-storage-pieces` five times on one with no two free blocks side by side.
17. **Values larger than an object.** A `LargeKey` names an entry that holds bytes. A client reads and writes
    them at any offset, at most 65,424 in one call (`LargeBytes`, `Transaction.write(_:at:count:from:)`), cuts
    off the end and renames the entry; a `Key<Value>` of the same name is refused, `.wrongSchema`. So nobody
    ever holds all of such a value in memory, the storage domain at most two of its pieces. What a transaction writes is
    in the store at once and in no revision: its edits keep a `LargeDraft` for the name (`SessionEntries`), and
    the commit writes the object that names the pieces' tree. A draft's tree is pinned, and the next one takes
    its place, so what a transaction writes over makes room for what it writes next. When a walk began
    in between, the older tree stays pinned beside the newer until the walk ends: the walk does not look under what is newer than itself
    (`Pins.replace`). A session is never shown the store's own objects of such a value.
18. **The proof of that.** `make test-large-values` gives the streamer (`Domains/Streamer`) a store of 40 MiB. It
    writes a run of pieces over and over in one transaction, more than the disk holds, and drops it; commits a
    film of 261 pieces; then changes that across the seam of two pieces, cuts it, writes another end and
    renames it, in one commit, while a snapshot keeps the film as it was. In three of four rounds the storage
    domain faults, in one as it makes room under an open transaction, in two in the commit that renames. The host
    then finds every byte.
19. **Reading all of it.** The disk may spoil what nobody reads, and a reader takes the second copy when the
    first is bad and tells nobody. A scrub (`StoreEngine.startScrubbing`, `goOnScrubbing`) reads everything
    both publications and the open sessions lead to, with both copies of what has two: the superblocks, the
    allocation maps from the top one down, then every object by the walk that making room uses
    (`StoreWalk`), which for a scrub reads values and pieces as well, notes damage and goes on past it. At the end
    it holds the maps against what it found: no block in use may be free. One bad copy is written again from
    the whole one, flushed and read back. A value has one copy: when that is bad, it is counted as lost, and
    so is anything with two bad ones, and what only that leads to is not read.
20. **Who asks for it.** An inspector, over a right of its own (`StoreInspector`, `InspectionRight`), which leads
    to no collection. It hears a `ScrubReport`: how much was read, how many copies were bad and are whole
    again, how many objects are lost, and the first block of each. The scrub takes the engine for a step
    as making room does, so sessions go on meanwhile (`SharedStore.scrub`). There is one set of marks: a scrub
    waits for a cycle that is under way, and a cycle that begins ends the scrub, as clients may wait for
    the room. Its report is then not complete, and asking again starts from the beginning. An inspector that waits no more has
    dropped its end of the request's `wish`, which ends the scrub at its next step. Nothing asks by itself yet.
21. **The proof of that.** `make test-storage-recovery` damages one copy of each thing that a store has twice
    and one piece of a value (`Tests/Boot/damage-store.py`), and boots a kernel with the inspector
    (`Domains/Inspector`): alone with the storage domain, and then beside the author and the reader, while the
    storage domain faults. It must find exactly that damage, and the host every copy as it was before. The inspector
    asks beside the churner as well, where scrubs give way to making room.

22. **Everything at once.** A trace is a list of steps, 64 bits each, that a seed makes (`Libraries/StoreTrace`).
    What a step does is worked out from the state it meets, so any part of a trace is one, and what goes wrong
    is shortened by leaving steps out. `TraceRunner` has a store do the steps and holds each answer against
    `TraceModel`, which keeps of every value the seed its bytes are made from. After a loss every collection must be at its
    last answered commit, or at the one that was under way, with all of it. There are two stores to do it. On
    the host it is the engine on a simulated disk, where the power goes, requests are refused, copies go bad
    and things are destroyed (`make test-storage-trace`). In the kernel it is the storage domain, as a client sees it:
    the replayer (`Domains/Replayer`) reads its trace from the store by a right of its own, and the storage domain
    faults in the middle (`make test-storage-replay`).

What two copies do not protect: when both of the newest superblock are lost, the disk looks as if the power had gone
while it was written, and the store opens as it was one publication before.

What files need beside this is not there: an identity that a rename keeps, directories, several names for one
file, one that is open when its name goes, holes that take no room, and a write made durable without a commit.

## The display

Three typed domains bring a starting screen to the virtio GPU: the painter draws it, the
compositor brings each frame to the display, and the display drives the device. The display is a
driver, supervised on a fresh grant for each life; the painter and the compositor outlive it. Their
messages are the `Screen` protocol (`Protocols/Screen`): `Screen`, the one size of every frame,
640x480 pixels of 4 bytes in `B8G8R8X8_UNORM`; `Surface`, a painter's pages and the number of the
frame drawn into them; and `DisplayLink`, the two channel ends of one life of the display.

1. **Commands.** `GPUControl` keeps one page for every command and its response: the command, a
   24-byte `virtio_gpu_ctrl_hdr` and its 32-bit words, at the page's start, which the device reads;
   the response at 2 KiB, 512 bytes the device writes. Every command asks for a fence
   (`VIRTIO_GPU_FLAG_FENCE`), so the device answers once it is done (virtio 1.3, 5.7.6.5). A
   response other than `OK_NODATA` or `OK_DISPLAY_INFO` stops the domain with a line. Only what
   the device says it wrote is read: short of the 24-byte header the response has no type, and
   short of the words a command asks for, `GET_DISPLAY_INFO`'s six of the first scanout, it has
   none; either stops the domain with a line.
2. **Setup, in each life of the display.** `GET_DISPLAY_INFO` gives the first scanout's size,
   which must be the screen's, 640x480 from the machine flags; `RESOURCE_CREATE_2D` makes resource
   1 of that size; the domain takes a frame of 300 pages, attaches it to the device and sends
   `RESOURCE_ATTACH_BACKING` with its memory entry, which the kernel writes; `SET_SCANOUT` puts the
   resource on the screen (5.7.6.1, 5.7.6.2). Then it hands the frame over to the compositor on
   its life's `frames` channel.
3. **The painter.** It draws into two surfaces of its own pages: the Swift bird once into each,
   then frame after frame only the bar under it, which fills over 120 frames, as a computer shows
   while it starts. The bird is drawn from an outline, in Swift (`SwiftLogo`): small and white in
   the middle of a black screen, a fifth of its height wide, sixteen cubic curves taken from
   DocC-Render's Swift icon in the toolchain (`SwiftBird`). `OutlineFiller` cuts each curve into 16
   straight edges, samples every pixel on a grid of four by four with the even-odd rule, and blends
   the colour over the pixel in the share of its samples inside, so the borders are smooth. The
   bar (`ProgressBar`) is 144 pixels of dark gray track, filled white from the left, `144 * n /
   120` columns at frame n. While the compositor shows one surface, the painter draws the next
   frame into the other; a surface moves to the compositor and back uncopied.
4. **The compositor.** For each surface, it copies the surface into the display's frame, the one
   copy, gives the frame back to the display on `drawn`, and once the display hands the frame over
   again, gives the surface back to the painter. The display, given the frame, sends
   `TRANSFER_TO_HOST_2D` and `RESOURCE_FLUSH`, the whole screen each time.
5. **A life ends.** The display's first life faults on purpose after frame 40, once it handed the
   frame back. Its end resets the device first (`DomainRegistry.end` closes device slots before
   the others), and the reset ends every attachment the port recorded: the frame, in the channel
   or with the compositor, stays a buffer but no longer an attached one, so no request can name it,
   and its pages go back when the compositor drops it. The compositor, finding its channels closed,
   waits for the next link: the kernel's grant maker (`DisplayLives`) makes each life's two
   channels, gives the display its ends, and sends the compositor the other two on `displays`. The
   next life sets the device up again, attaches a new frame, and the compositor shows frame 41
   through it; the painter only waits a little longer. Each life has a page account of its own, so
   the first life's frame never counts against the second. When the supervisor lets the display go,
   it closes `displays` (`Supervisor.whenLetGo`), so the compositor never waits for a life that
   will not come, and closes the console channels made ahead for lives that never started, so the
   boot never waits for their lines: a display that ends without a fault, refusing the screen it
   found, has only one life.
6. **The hold.** After the last frame the compositor drops the display's frame, while the device
   could still read it: the port keeps its pages until the device's reset, as in E4. It says the
   last frame is shown on a channel to the kernel and waits on a channel the kernel closes: a
   kernel task (`ScreenHold`) sleeps a second first, so `make test-display` has time to take a
   screenshot through QEMU's monitor before the reset replaces the screen. `check-display.py` draws
   frame 120 again, from the bird's curves in `SwiftBird.swift` and the bar's numbers: a pixel of
   the bar, or wholly inside or outside the bird, must match exactly, and a border pixel within two
   samples of coverage, as the domain computes in 32-bit floats. The compositor's end closes
   `drawn`, the display's second life ends, the device is reset, and the kernel says which frames
   went back when. `make run-display` boots a kernel built with `DISPLAY_WATCHED`, whose hold is
   thirty seconds, with QEMU's screen in a window (`-display cocoa,zoom-to-fit=on` in place of
   `-display none`), so a person can see the screen once they resize the window.

## What is assumed before the device tree is read

Everything the kernel believes about the board before it can ask is in
`Kernel/Platforms/QEMUVirt`, each fact cited where it is defined:

- where RAM starts, where the loader leaves the device tree and where the kernel is linked
  (`memory-map.ld`), because the kernel must be linked somewhere;
- the early console's registers (`Platform.swift`);
- that PSCI is called through `hvc` (`Platform.FirmwareConduit` in `Platform.swift`).

The last two exist because `panic` must work before and while the device tree is read. A second
board is a second directory; `boot.S` and `kernel.ld` are the same on every AArch64 board.

## How a boot is judged

`Tests/Boot/boot-test.sh` runs QEMU under a timeout and names the outcome:

| Outcome | Meaning |
| --- | --- |
| `pass` | QEMU exited by itself, a line is exactly `someOS: BOOT PASS`, and `someOS: PANIC: ` appears nowhere. |
| `panic` | QEMU exited by itself and `someOS: PANIC: ` appears anywhere, at the start of a line or not. |
| `hang` | The timeout ended QEMU. |
| `qemu-error` | QEMU exited by itself with a failure status. |
| `no-marker` | QEMU exited by itself with neither line. |

`make test` also builds kernels that panic, halt, trap and fault on purpose, to show that the
harness tells each from a pass, and accepts each only for its deliberate cause:

- the panic must give the reason `deliberate panic for the boot test`, whatever line it is on;
- the hang must print the banner line, then neither the pass marker nor the panic prefix, and take
  no exception at all;
- the trap and the fault must print their fault line and take exactly that exception, then the
  power-off call. `check-fault.sh` compares the PC and syndrome with QEMU, resolves the trap
  to its Swift line and checks the data abort address, load instruction and preceding half line.
  The deliberate load runs with SP pointing outside RAM so the handler must switch stacks.

`check-exception-log.sh` reads QEMU's log: after a pass or the deliberate panic the only exception
must be the power-off call, and after the deliberate hang the log must be empty. With
`--interrupts <n>`, used for the boots that tick, the timer's interrupts may come first: at least
`n` of them, each from EL1 and each returned from. With `--boxes`, used for the boots that run
boxes, every exception taken from EL0 is the box's: there must be a supervisor call among them,
and they and the returns to EL0 are set aside before the kernel's own exceptions are checked. Any
exception from EL0 fails the other boots. With `--domain-faults <n>`, used for the boots that run
every demonstration, exactly `n` breakpoints and data aborts taken from EL1 to EL1 are the typed
domains' contained faults and are set aside too. A tick that preempts a typed domain returns to
`arch_preempted`, which returns once more to the preempted code unless the domain was stopped; with
`--preemption-point <address>`, the address of `arch_preempted` in the image, the returns from EL1
to EL1 may number up to one more per return to that address. `check-fault.sh` reads the last fault
the kernel took at EL1, after any box's exceptions and any domain's contained faults.

The serial output is judged as bytes, whatever the locale, so a byte that is not UTF-8 cannot hide
a panic behind it. `make test` first runs `harness-self-test.sh`, which feeds the boot test chosen
output through a fake QEMU and checks that every outcome above, and every requirement, is told
apart.

## Left simple on purpose

| What | When it starts to matter |
| --- | --- |
| A fault prints one line: no register dump, no backtrace. | The first bug `llvm-symbolizer` on the pc cannot explain. |
| A fault never returns, and all thirteen vectors but the kernel's interrupt and a box's two lead to one path. | A kernel page fault that is resolved, such as a stack that grows. |
| All free RAM is mapped at once, so a wild pointer into a free frame does not fault. | When mapping frames only while they are allocated is worth table changes, and TLB maintenance, on every allocation. |
| The frame allocator scans its bitmap first fit, word by word: no free lists, no buddy system. | Allocations that need to be fast, or memory far larger than QEMU's. |
| The heap is first fit over one address-ordered free list, linear in the number of free blocks. | A profile says allocation matters: size classes then. |
| The heap never shrinks; a domain's arena is torn down whole, by its regions' frames. | A heap that must give frames back while it lives. |
| A typed domain has one thread and an arena of a fixed size, 64 frames unless its program says otherwise; a full arena ends the domain. A job routed by its address assumes the runtime's jobs are their tasks. | Many domains, a domain that must grow, a runtime whose jobs live apart from their tasks. |
| A domain's console write blocks its thread on the console channel. | A domain that must not stall when the console is slow. |
| One kernel reader shows all the console channels that share its readiness event, whole lines first; a line longer than a channel's buffer is shown in parts. | A console that many domains write to at once, or a log with its own buffer. |
| A box with no thread stack free stops the kernel, where a typed domain ends not started. | Boxes started by something other than the boot's demonstrations. |
| Slots a message carries count against their maker's quota, wherever they are, but against no quota of the domain they arrive at. | A domain that floods another with capabilities: a quota of what a domain holds as well. |
| Only a domain's own code inside a job is preempted; kernel code, a domain's included, runs until it gives the CPU away. | A kernel whose own work must share the CPU on time. |
| A domain's own-code stack is a thread stack, 16 KiB, taken for each life; the kernel stack has no check of its own depth beyond its guard. | A domain that needs a deeper stack, or many domains at once in the thread-stack region. |
| A supervisor watches one domain, with a fixed budget of 3 restarts in 100 ticks; a stop is for good; the slots lent to every life are those its grant held at the first start, or, for a driver, every life is a new domain on a grant the composition root's closure makes. | Supervision trees, restart strategies over several children, a peer that reconnects to a driver's next life by itself. |
| Only failed run-time checks, overflows of the domain's stack and a full arena are contained; a domain cannot cause another fault in its own code without `unsafe`. A fault in the middle of a runtime operation on shared state, such as a `swift_once`, is not undone. | A domain that faults while it receives, or a runtime with shared state a domain's code drives. |
| The kernel lock also protects the kernel heap. Its hooks refuse exception context. | Measurements show the heap needs its own lock. |
| Threads are cooperative: round robin with no priorities; a thread that never yields keeps the CPU. | A kernel thread that must run on time. |
| A sleeper is woken only when the scheduler looks: at a switch, or by the idle thread after an interrupt, so up to a tick late; the sleep list is a sorted array. | Timekeeping finer than a tick, or many sleepers. |
| An event remembers at most one signal. A broadcast wakes only current waiters. | A semaphore's count. |
| One executor thread for every task; no priorities, no task executors, no main actor. A long job without an `await` holds everyone back. | A task that must run on time, or tasks on several CPUs. |
| A task's deadline is looked at only at switches; no one-shot timer for the nearest one. | A task that must wake on time to less than a tick. |
| The concurrency runtime's diagnostics panic with a fixed reason; its own message is lost. | Debugging the runtime itself. |
| A thread stack is 16 KiB, fixed, and its slot's frames are never given back to the frame allocator. | Many short-lived threads, or one that needs a deep stack. |
| The boot thread's stack is the boot stack, and it has no slot. | Never, unless the boot thread ends. |
| Out of memory is a panic, for Swift's implicit allocations and every other. | A subsystem that wants an allocation that can fail. |
| The hash seed is constant. | Untrusted keys in a kernel dictionary. |
| The call-graph check allows `br`, which jump tables use; an indirect tail call would escape it, and the run-time check catches it instead. | An indirect tail call in a handler. |
| Only the first memory node is used, and the window and the image are carved out of it as one stretch with anything between them. | A board with several memory banks or reserved regions. |
| No kernel mapping is ever removed or changed, so the kernel's tree needs no TLB maintenance; a box's tree is never changed either, only dropped whole with its identifier's TLB entries. | An unmap within a live box, such as `munmap`. |
| A box has one thread, a fixed budget of 64 frames and a fixed 64 KiB stack; its heap only grows; programs come from the bundle, static executables only. | A C library's `malloc` that wants memory back, threads in a box, programs from storage, shared libraries. |
| The C library's port gives `_exit`, `sbrk` and one console stream; `stdin` reads nothing; there are no files, no time and no `main` arguments. | A program that opens a file, reads input or asks the time: the POSIX personality. |
| picolibc is built with no thread-local storage and no locks, as a box has one thread. | Threads in a box. |
| A stopped box ends at its next interrupt or call. A stop wakes a writer waiting for room. | A parent that must end a box at once, whatever it waits for. |
| `nG` is checked only by the host tests' pinned bits: QEMU's TLB keeps no entry across a change of tables, so a global box page would not show in a boot. Two boxes under one identifier do show. | Real hardware, where a missing `nG` lets one box read another's page. |
| A box's call blocks its thread; there is no asynchronous call interface yet. | Typed domains and the POSIX personality, which the vision gives an asynchronous interface. |
| The kernel's mappings are in every box's tree, unreachable from EL0 but walkable by speculation. | A CPU prone to speculative reads across privilege: then boxes get trees without the kernel (KPTI). |
| Table writes are ordered for the walker only by the final `dsb ish`; no barrier between filling a new table and linking it. | Real hardware that walks speculatively; QEMU walks only on a miss. |
| No interrupt stack and no nesting; every register, SIMD included, is saved on every interrupt, 800 bytes on the interrupted thread's 16 KiB stack. | Smaller thread stacks; measured interrupt latency. |
| The handler recognizes the timer, two software signals and the adopted lines, one bit each for shared interrupts 0 to 63. | A device numbered past 63. |
| GICv2 only, one priority; a shared line goes to the boot core alone, so its interrupt waits for that core, and is delivered at the next switch on any core. | Interrupt latency that matters, a GICv3 board. |
| A device line has one holder; every waiter wakes at an interrupt, and the first to take it wins. | Lines shared between devices or drivers. |
| A page buffer is one contiguous run of frames, zeroed whole when taken; an allowance is a fixed number of pages, set by the grant. | A buffer larger than any free run, or an allowance that grows. |
| Virtio: the modern MMIO transport only, one queue (queue 0), split rings, a request a chain of at most 4 buffers and 8 segments with no indirect descriptors, the features each device type lists and no others, one device of each type, configuration fields of 32 and 64 bits only, read by the kernel. Coherent DMA at physical addresses, no IOMMU; the ring barriers are `DMB ISH`, which suits QEMU's devices, running on the host's cores. | A device with several queues, indirect descriptors, a device behind an IOMMU or one outside the inner shareable domain. |
| The screen is one size, 640x480, which the display requires of its first scanout. The compositor brings one painter's surfaces to one resource, copying the whole surface into the display's frame each time, and the display transfers the whole screen; no damage list, no page flips, no blending of several surfaces. The painter draws one picture, filled outlines and rectangles in solid colours, with no gradients, text or images; white and gray on black, so the screenshot does not show the order of the colour channels. The painter has no timer: its 120 frames go by as fast as the machine draws them, in under a second in QEMU. No cursor, no 3D, no EDID, no blob resources; an attached buffer is one run of frames, so one memory entry, and stays attached until its slot closes or its device is reset; no `DETACH_BACKING`. | Several screens or windows, damage rectangles, page flips between resources, or frames paced by a clock. |
| The disk serves one request at a time with one header page. Clients ask for its geometry on the same channel. No partitions, no cache, no discard or write-zeroes; a flush reaches the device only when it offers `FLUSH`. | Several requests in flight at once. |
| A client that waits for room gets none kept for it: another may take it first, and then it waits again. One that gives up keeps its place among the 16 until the cycle ends. Nobody is told when room comes after a wait ended in `.full`. The author waits for none. | Many clients that compete for the last room, or one that must not be overtaken. |
| An object in pieces stays so until its value is stored again: nothing moves objects to make longer runs. Each piece is read and written by itself, through a buffer it is copied from or into. | A store that has been nearly full for long, whose large values are read often. |
| A domain whose clients have all left ends only once the cycle under way has: about two seconds on an empty disk of 1 TiB, in QEMU, and longer on a full one. | A machine that must turn off at once. |
| The walk that finds free blocks reads every object that has links, each time. Marks of more than four zones go to the disk. One object of a client's that is damaged and has links ends the cycle, and nothing is freed while it is reached. | A disk so large that a cycle takes too long beside its clients, or one that loses blocks. |
| The author settles only a commit the storage domain ended in. Ended under any other call, it gives up with a line. | A client that must go on through every end of a service it uses. |
| The storage domain is trusted to stay in its blocks, as its right to the disk reaches all of it. It keeps 4 sessions at once, whoever opens them, so one client can leave the others none, and serves one request for the store at a time; its clients are queued before it starts. | A second client of the disk that must be safe from it; clients that come later. |
| The kernel's image holds no Unicode tables, so a domain compares strings by their bytes. | Text that comes from people: sorting it, or finding it in another spelling (`libswiftUnicodeDataTables.a` of the toolchain). |
| Loss of both copies of the newest publication can look like an interrupted write. | Detecting that loss requires an independent record of the latest generation. |
| A virtio request whose domain drops it, or is cancelled while it waits, stays with the device until the device's slot closes and the device is reset, at the latest when its life ends, since a driver's next life starts on a fresh grant. | Taking back one abandoned request without resetting the device (`VIRTIO_F_RING_RESET`). |
| Direct boot relies on QEMU's interrupt reset state. EFI clears peripheral enables and pending bits. Both use Group 0. | Other interrupt controllers or firmware configurations. |
| The tick rate is a plain number; the deadline is not re-synchronized after a long stall. | Timekeeping finer than a tick, or a wall clock. |
| `panic` waits up to one tick for the other cores to halt, then warns if any failed to respond. | A machine that needs a different stop deadline or a way to halt an unresponsive core. |
| The PL011 driver polls and leaves the baud rate alone. The console owns the port. | A real UART or a separate input service. |
| Device tree: a single memory bank, fixed reservations, identity-only reserved ranges, no phandles, 128 children at most. | A device behind a bus, or a second board. |
| All registers are 32 bits wide, and a register with no read or write side effect has both `load` and `store`. | The first 64-bit register. |
| Nothing ties a `Register` to the lifetime of its `MMIORegion`. | When a region can be unmapped or a driver torn down. |
| `MMIORegion(identityMapped:)` trusts its caller to have mapped the addresses; two files may call it. | A driver whose registers are mapped elsewhere than at their own address. |
| One build configuration, `-Osize -g`. | When stepping through optimized code becomes painful. |

## Repository map

What each folder holds. Each layer under `Kernel/` is one Swift module, so the compiler enforces
which way dependencies point **(default)**; the table below, "Where is X", finds a concern's files.

Built:

- `Loader/EFI` — firmware interfaces and machine transition. `Loader/Support` holds pure
  byte readers and validation. `Tests/UEFI` owns the independent recipient and VM harness.
- `Kernel/Platforms/QEMUVirt` — module `Platform`, imports `Support`. What the kernel assumes
  about the board before it has read the device tree (`Platform.swift`: the early console's
  registers and the firmware conduit), and the board's part of the linker script
  (`memory-map.ld`: where RAM starts, where the loader leaves the device tree, where the kernel
  is linked). `Arch` and `Drivers` import it; `Core` never does.
- `Kernel/Arch/aarch64` — module `Arch`, imports `Support` and `Platform`. Everything that knows
  the CPU.
  - `Boot/`: the linker script's section layout, guard pages and boot table pool, and the entry
    stub, which builds the boot tables and turns translation on.
  - `Exceptions/`: the vector table, the fault path, the decoding of a fault for `panic`, the
    interrupt entry that saves and restores the interrupted code's registers, and the way into a
    box at EL0 and back out (`BoxEntry.S`).
  - `Box/`: a box's address space (`BoxAddressSpace`), its registers while it does not run, the
    run of a box (`Machine.runBox`), the registers a box shares with the kernel
    (`SharedRegisters`), and the bundle of programs linked into the image, from the Makefile's
    `BUNDLED_PROGRAMS`.
  - `Timer/`: the EL1 virtual timer, given the boot authority's timer grant, and the system
    counter as `Machine` reads it.
  - `Machine/`: the public `Machine`, which is all `Core` sees of the CPU, with the exception
    level, the firmware call and the memory map internal to the module, and their assembly.
  - `Memory/`: the kernel's memory as `Core` sees it (`KernelMemory`, `adoptMemory`, the early
    console's mapping, boxes' address spaces and identifiers), the live tables read in place, the
    boot table pool, the start-state audit of the image's protection, and `MappedBytes`, the bytes
    of RAM the kernel reads and fills for a box.
  - `include/`: also `BoxFrame.h`, the box frame's layout, which the assembly and Swift share.
  - `Threads/`: a thread's stack and its context, the switch between threads in assembly
    (`context.S`), which also switches `TPIDR_EL1`, the thread's block of thread-local storage;
    the kernel's per-thread words and the resume point a fault abandons code to (`abandon.S`,
    `Machine+Abandon.swift`); and the check that a call keeps the callee-saved registers
    (`register-check.S`).
  - `Runtime/`: the C symbols the compiler expects.
  - `include/`: the Clang module `ArchAssembly`, which declares the assembly to Swift.
- `Kernel/Arch/host-stub` — a second module `Arch`, for `make test-hosted-seam` only: the public
  interface of `Kernel/Arch/aarch64` that the modules above use, every body a trap, no logic. Lint
  keeps it to names `aarch64` declares.
- `Kernel/Drivers` — module `Drivers`, imports `Support` and `Platform`. The only code that knows MMIO addresses
  and register layouts. `MMIO/` is the fenced register access, with read-only and write-only
  registers; `Discovery/` claims devices from the device tree, each once, and hands out their
  registers and interrupts; `Interrupts/` is the GICv2 driver, its routing of shared lines, and the
  interrupt line with its trigger; `DomainDevices/` claims a device whose driver is a typed domain;
  `Virtio/` finds the devices behind the MMIO slots in one pass and manages the transport and split rings.
  `Serial/` is the PL011, the early console and the console handed over to the discovered port.
- `Kernel/someOS` — module `someOS`, imports only `_Concurrency`, which it re-exports, and
  `_Volatile`, for `DeviceRegisters`. What a typed domain imports, with the protocols: its capabilities
  (`Console`, `Sender`, `Receiver`, `DeviceRegisters`, `DeviceInterrupt`, `PageAllowance`,
  `PageBuffer`, `AttachedBuffer` and `VirtioDevice`, each a
  slot name the domain cannot forge, since their initializers are `package` and domains are built
  without the kernel's package name), typed channels (`makeChannel`, `Pair`), `Transferable`, which
  a message conforms to and whose witness, which only someOS makes, names the capabilities a
  message carries, `DomainProgram`, which a domain's entry type conforms to, and the package-only
  link to the kernel's services (`KernelServices`, `KernelLink`).
- `Domains` — the typed domains, one folder and one module each, built under the domain rules
  (`Tools/check-domain.sh`) against `someOS` and the protocols, and imported by `Core`, which
  starts them.
  Today `Greeter`; `Ping` and `Pong`, which talk over channels; `Faulter`, which fails in the way
  its grant names, and `Watcher`, which waits on a faulter's channel; `Clock`, the driver of the
  real-time clock, `Filler` and `Checker`, which pass a page buffer, `Entropy`, which drives
  virtio-rng, `Disk`, which drives virtio-blk, `Scribe`, its client, `Storage`, which keeps a store
  on the disk, its clients `Author`, `Reader`, `Hoarder`, `Churner`,
  `Streamer` and `Replayer`, the last four for self-test kernels alone,
  as is `Inspector`, which has the store read and checked,
  `Painter`, which draws a
  starting screen, `Compositor`, which brings its frames to the display, and `Display`, which
  drives virtio-gpu. The persistent boot profile starts `Keyboard` when it finds a
  VirtIO keyboard.
- `Libraries` — the libraries, one folder and one module each, which protocols and domains may
  import: today `StoreFormat`, the store's format and its hash, and in `Space`, `Trees`, `Engine`
  and `Reclaim` what keeps a store on a disk of any size and makes room in it; and `StoreTrace`, random steps for a
  store and the model of what it should then hold, for the tests on the host and the replayer.
  `KeyboardLayout` translates input events to ASCII and holds the keyboard's modifier state.
- `Protocols` — the protocols, one folder and one module each, which domains import besides
  `someOS`: today `Block`, a disk's requests and answers, `Store`, the rights to a store's
  collections, snapshots and transactions, and `Screen`, the screen's size, a
  painter's surfaces and the links to each life of the display.
- `Kernel/Core` — module `Core`, imports `Arch`, `Drivers`, `Support`, `someOS` and the domains. The portable kernel:
  today `Boot/` (the first Swift code, the boot's ticks and the heap's demonstration),
  `Interrupts/` (the interrupt handler, the tick, and whether an exception is being handled),
  `Devices/` (a driver domain's register window, interrupt line and virtio port),
  `Memory/` (the kernel heap, which also hands out thread stacks and boxes' address spaces, and
  the runtime's three allocation hooks, which send a typed domain's allocations to its arena),
  `Domains/` (the hardware domain, a box: its thread, its calls, its capabilities and its console
  channel; the typed domain: its thread, arena and executor, its own code and the faults contained in it; the slots of every capability, boxes' and typed
  domains', in the registry; channels; and the services someOS calls), `Threads/` (the kernel thread, the scheduler
  and events), `Concurrency/` (the
  executor of Swift's tasks, the clock tasks sleep by, and the C names the concurrency runtime
  calls) and `Panic/`. It alone imports `_Concurrency`.
- `Kernel/Support` — module `Support`, imports nothing from the kernel (only the standard
  library's `Synchronization`). Pure logic with no hardware in it, also built and tested on the
  host: `Authority/` (the boot authority, the one root of every right to touch hardware), `Box/`
  (a box's layout, frame budget, address space identifiers and record of mappings, the trap
  interface's calls and errors, the decoding of a box's exceptions, and the reader of ELF
  executables), `Exchange/` (the slot table, which says who holds each capability, and a channel's
  state: its ring of messages and its waiters),
  `DeviceTree/` (the reader of the flattened device tree), `Formatting/`, `Memory/` (addresses,
  page arithmetic, the device memory mapper, the page frame allocator, the heap), `Threads/` (the
  thread-stack region's slots, the run queue, the events' wait queue and the sleeping tasks' list),
  `Time/` (a span of time in counts of the system counter), `Translation/` (VMSAv8-64 descriptors and
  tables), `Interrupts/` (device line state) and `Virtio/` (descriptor chains, ring indices and the rules of a request's layout).
- `Programs` — the programs boxes run, built apart from the kernel and carried in its image:
  `box.ld`, their linker script, `include/Trap.h`, the trap interface's numbers and its C
  functions, `runtime/`, the `_start` of C programs with no library, one assembly or C file per
  program, `libc/`, the port of picolibc to the trap interface, and `standard/`, the programs on
  it.
- `Tests/SupportTests` — host unit tests, in folders that mirror `Kernel/Support`.
- `Tests/LibraryTests` — host unit tests of the libraries, one folder for each.
- `Tests/Boot` — the boot test: runs QEMU under a timeout and classifies the outcome; its
  self-test and the fake QEMU it runs against.
- `Tests/Build` — `Rejected/`, sources that must fail to compile with the kernel's flags, each
  for the reason its first line names, `Rejected/Domain/` those that must fail as a typed domain,
  and `Accepted/Domain/`, sources that must build as one; `exception-paths.sh`, the call-graph check of the exception
  handlers; `hosted-seam.sh`, the build of everything above `Arch` for macOS; and the test of the
  build itself.
- `Tests/Breakages` — one file for each place `make test-breakages` breaks in a copy of the tree, and the test
  that must notice.
- `Tests/Lint` — the source checks `make lint` runs.
- `Tools` — `build-step.sh`, which runs one build step only when its command or the contents of
  its inputs changed; `build-concurrency.sh`, which builds the embedded concurrency runtime;
  `build-picolibc.sh`, which builds the C library; `check-domain.sh`, the domain rules, run before
  a typed domain is compiled.
- `Makefile` — the build, and every entry point above.
- `Package.swift` — the host tests only. The kernel is not a package product.
- `build/`, `.build/` — build output and boot-test logs; git-ignored.
- `artifacts/` — design specs, logs and scratch output; git-ignored.

Planned **(default)**:

- `Kernel/Arch/host` — the hosted implementation of the interface `Arch` gives `Core`.
- `Host` — the macOS application the hosted system runs in, and the host drivers (file as disk,
  window as console and display, Metal). With `Kernel/Arch/host`, the only code that may import
  macOS modules.
- `System` — services that run as typed domains above the kernel: storage, display, network.
- `Personalities` — the POSIX layer and the C library port.
- `Products` — composition roots: one per product, saying what starts with which capabilities.

## Where is X

| Concern | Folder | Entry file |
| --- | --- | --- |
| Build and every entry point | repository root | `Makefile` |
| EFI loader and boot disk | `Loader/EFI`, `Loader/Support`, `Tools` | `Loader.swift`, `KernelFile.swift`, `uefi-image.py` |
| EFI RAM adoption | `Kernel/Support/Memory`, `Kernel/Support/DeviceTree`, `Kernel/Arch/aarch64/Memory` | `FirmwareMemory.swift`, `DeviceTree+Reservations.swift`, `Machine+Memory.swift` |
| Persistent console | `Kernel/Core/Boot`, `Kernel/Support/Formatting`, `Kernel/Drivers/Serial` | `ProductBoot.swift`, `ConsoleLine.swift`, `PL011.swift` |
| Keyboard | `Domains/Keyboard`, `Libraries/KeyboardLayout`, `Kernel/Core/Boot` | `Keyboard.swift`, `USKeyboard.swift`, `KeyboardInput.swift` |
| EFI kernel tests and launcher | `Tests/UEFI`, `Tools` | `product.py`, `keyboard.py`, `run-uefi.py` |
| EFI handoff fixture | `Tests/UEFI` | `kernel.S`, `boot.py` |
| Memory map | `Kernel/Platforms/QEMUVirt`, `Kernel/Arch/aarch64/Boot`, `Machine` | `memory-map.ld`, `kernel.ld`, `MemoryMap.swift` |
| Turning translation on, the boot tables | `Kernel/Arch/aarch64/Boot` | `boot.S` |
| Descriptors and tables as pure logic | `Kernel/Support/Translation` | `TranslationDescriptor.swift`, `TranslationTables.swift` |
| The kernel's address space, mapping devices, the audit | `Kernel/Arch/aarch64/Memory` | `KernelMemory.swift`, `LiveTranslation.swift`, `TranslationAudit.swift` |
| What is assumed about the board | `Kernel/Platforms/QEMUVirt` | `Platform.swift` |
| The hosted seam's check | `Kernel/Arch/host-stub`, `Tests/Build`, `docs` | `NotHosted.swift`, `Machine/Machine.swift`, `hosted-seam.sh`, `HOSTED_SEAM.md` |
| Exception vectors, faults, interrupt entry | `Kernel/Arch/aarch64/Exceptions` | `Vectors.S`, `Fault.swift` |
| The CPU's timer | `Kernel/Arch/aarch64/Timer` | `Timer.swift` |
| Interrupt controller, interrupt lines | `Kernel/Drivers/Interrupts` | `GICv2.swift`, `GICv2+SharedLines.swift`, `InterruptLine.swift` |
| Page buffers and allowances | `Kernel/someOS`, `Kernel/Core/Memory`, `Kernel/Support/Memory`, `Kernel/Core/Boot`, `Domains` | `PageBuffer.swift`, `PageAllowance.swift`, `BufferFrames.swift`, `PageAccount.swift`, `PageQuota.swift`, `BufferDemonstration.swift`, `Filler/Filler.swift`, `Checker/Checker.swift` |
| Virtio devices: the slots, the transport, the rings, chains, DMA | `Kernel/Drivers/Virtio`, `Kernel/Support/Virtio`, `Kernel/Core/Devices`, `Kernel/someOS`, `Kernel/Core/Boot`, `Domains` | `VirtioInventory.swift`, `VirtioDiscovery.swift`, `VirtioTransport.swift`, `SplitQueue.swift`, `VirtqueueIndices.swift`, `ChainLayout.swift`, `VirtioPort.swift`, `VirtioDevice.swift`, `VirtioChain.swift`, `VirtioWritableChain.swift`, `UsedChain.swift`, `VirtioRequest.swift`, `EntropyDemonstration.swift`, `Entropy/Entropy.swift` |
| The disk: the block device, its protocol, its client | `Domains/Disk`, `Protocols/Block`, `Domains/Scribe`, `Kernel/Core/Boot`, `Tools` | `Disk.swift`, `VirtioBlockRequest.swift`, `BlockGeometry.swift`, `BlockRequest.swift`, `BlockReply.swift`, `Scribe.swift`, `DiskDemonstration.swift`, `DriverDemonstration.swift`, `disk-image.py` |
| The store's format: the hash, objects, schemas, values | `Libraries/StoreFormat`, `Tests/LibraryTests/StoreFormat` | `ObjectHeader.swift`, `ObjectContents.swift`, `StoredValue.swift`, `SHA256.swift` |
| The store: its layout, free blocks, trees, publications, the host's reader | `Libraries/StoreFormat/Space`, `Libraries/StoreFormat/Trees`, `Libraries/StoreFormat/Engine`, `Tests/LibraryTests`, `Tools` | `StoreLayout.swift`, `BlockMap.swift`, `ObjectSpace.swift`, `ObjectSeal.swift`, `FragmentDescriptor.swift`, `StoredTree.swift`, `TreeRewrite.swift`, `Publication.swift`, `StoreOpening.swift`, `StoreEngine.swift`, `EntryEdits.swift`, `KnownObjects.swift`, `EngineRecoveryTests.swift`, `OpeningCutShortTests.swift`, `OpeningOfDamagedStoresTests.swift`, `check-store-images.sh`, `read-store.py` |
| Values larger than an object: pieces, drafts | `Libraries/StoreFormat/LargeValues`, `Protocols/Store`, `Domains/Storage`, `Domains/Streamer`, `Tests/LibraryTests/StoreFormat/LargeValues` | `LargeValue.swift`, `LargeDraft.swift`, `ChunkPart.swift`, `StoreEngine+LargeValues.swift`, `ObjectSpace+Chunks.swift`, `LargeKey.swift`, `LargeBytes.swift`, `SessionEntries.swift`, `SharedStore+LargeValues.swift`, `Streamer.swift`, `Reel.swift`, `Film.swift`, `LargeValuesDemonstration.swift`, `GibibyteTests.swift`, `LargeValueRecoveryTests.swift`, `LargeValueReclaimTests.swift` |
| Making room in the store: which revisions stay, the walk, pins, freeing | `Libraries/StoreFormat/Reclaim`, `Tests/LibraryTests/StoreFormat/Reclaim` | `StoreEngine+Reclaiming.swift`, `AgeRule.swift`, `HistorySelection.swift`, `HistoryPruning.swift`, `RootWalk.swift`, `StoreWalk.swift`, `BlockMarks.swift`, `Pins.swift`, `ReclaimInterleavingTests.swift`, `ReclaimRecoveryTests.swift` |
| Reading all of the store: the scrub, its right, its repairs | `Libraries/StoreFormat/Scrub`, `Protocols/Store`, `Domains/Storage`, `Domains/Inspector`, `Kernel/Core/Boot`, `Tests/LibraryTests/StoreFormat/Scrub`, `Tests/Boot` | `StoreEngine+Scrubbing.swift`, `StoreScrub.swift`, `MapScrub.swift`, `ObjectSpace+Examining.swift`, `BlockMap+Scrubbing.swift`, `ScrubReport.swift`, `StoreInspector.swift`, `InspectionRequest.swift`, `SharedStore+Scrubbing.swift`, `InspectionRight.swift`, `StoreInspection.swift`, `Inspector.swift`, `Inspection.swift`, `ScrubTests.swift`, `ScrubRecoveryTests.swift`, `damage-store.py` |
| Random traces of a store: their model, the faults, shortening, the replay | `Libraries/StoreTrace`, `Domains/Replayer`, `Kernel/Core/Boot`, `Tests/LibraryTests/StoreFormat/Trace` | `TraceStep.swift`, `TraceGenerator.swift`, `TraceModel.swift`, `TraceTarget.swift`, `TraceRunner.swift`, `EngineTarget.swift`, `TraceFaults.swift`, `DestroyedStore.swift`, `TraceCase.swift`, `TraceShrinker.swift`, `TraceRun.swift`, `TraceTests.swift`, `ServedStore.swift`, `Replayer.swift`, `StorageReplayDemonstration.swift` |
| The storage domain: sessions, rights, commits, its protocol, its clients, the host's checks | `Protocols/Store`, `Domains/Storage`, `Domains/Author`, `Domains/Reader`, `Domains/Hoarder`, `Domains/Churner`, `Kernel/Core/Boot`, `Tests/Boot` | `Store.swift`, `Transaction.swift`, `Session.swift`, `Storage.swift`, `StorageService.swift`, `SessionState.swift`, `SharedStore.swift`, `SessionHold.swift`, `Housekeeping.swift`, `SpaceTicket.swift`, `DiskExtent.swift`, `DiskMedium.swift`, `StorageRefusal.swift`, `StorageFault.swift`, `CommitPoint.swift`, `CommitWatch.swift`, `Author.swift`, `Reader.swift`, `HandmadeSession.swift`, `Hoarder.swift`, `Churner.swift`, `Shelf.swift`, `StorageDemonstration.swift`, `StorageRound.swift`, `StorageLives.swift`, `StoreRight.swift`, `StorageLimitsDemonstration.swift`, `StorageSpaceDemonstration.swift`, `check-store.py`, `unfit-disk.py` |
| The display: the GPU, attached buffers, the painter and the compositor, the screenshot | `Domains/Display`, `Domains/Painter`, `Domains/Compositor`, `Protocols/Screen`, `Kernel/someOS`, `Kernel/Core/Devices`, `Kernel/Drivers/Virtio`, `Kernel/Core/Boot`, `Tests/Boot` | `Display.swift`, `GPUControl.swift`, `Painter.swift`, `SwiftLogo.swift`, `ProgressBar.swift`, `OutlineFiller.swift`, `SwiftBird.swift`, `Compositor.swift`, `Surface.swift`, `DisplayLink.swift`, `AttachedBuffer.swift`, `VirtioPort.swift`, `DisplayDemonstration.swift`, `DisplayLives.swift`, `ScreenHold.swift`, `check-display.py` |
| Driver domains: the device, the capabilities, delivery | `Kernel/Drivers/DomainDevices`, `Kernel/Support/Interrupts`, `Kernel/Core/Devices`, `Kernel/someOS`, `Kernel/Core/Boot`, `Domains` | `DomainDevice.swift`, `DeviceLineState.swift`, `DeviceLine.swift`, `DeviceRegisters.swift`, `DeviceInterrupt.swift`, `ClockDemonstration.swift`, `Clock/Clock.swift` |
| The interrupt handler and the tick | `Kernel/Core/Interrupts` | `InterruptPath.swift` |
| Entry from reset | `Kernel/Arch/aarch64/Boot` | `boot.S` |
| The machine as `Core` sees it | `Kernel/Arch/aarch64/Machine` | `Machine.swift` |
| CPU operations in assembly | `Kernel/Arch/aarch64/Machine`, `include` | `cpu.S`, `ArchAssembly.h` |
| Power off, firmware calls | `Kernel/Arch/aarch64/Machine` | `PSCI.swift` |
| Starting the other cores, their numbers | `Kernel/Core/Boot`, `Kernel/Arch/aarch64/Machine`, `Kernel/Arch/aarch64/Boot`, `Kernel/Support/Cores` | `CoreStartup.swift`, `Machine+Cores.swift`, `boot.S`, `CoreIndex.swift`, `PerCore.swift` |
| Symbols the compiler expects | `Kernel/Arch/aarch64/Runtime` | `CompilerRuntime.S` |
| Device registers | `Kernel/Drivers/MMIO` | `MMIORegion.swift`, `Register.swift` |
| Claiming devices from the device tree | `Kernel/Drivers/Discovery` | `DeviceInventory.swift`, `Device.swift` |
| Reading the device tree from RAM, the firmware conduit | `Kernel/Arch/aarch64/Machine` | `DeviceTreeBlob.swift`, `PSCI.swift` |
| Console | `Kernel/Drivers/Serial` | `EarlyConsole.swift`, `Console.swift`, `PL011.swift` |
| What domains write to the console: the buffer, its writers and its reader | `Kernel/Core/Domains`, `Kernel/Support/Console` | `ConsoleChannel.swift`, `ConsoleChannelState.swift` |
| Random steps of the kernel's bookkeeping beside a model, on the host | `Tests/SupportTests/RandomSteps` | `StepModel.swift`, `RandomSteps.swift`, `ConsoleChannelModel.swift`, `SupervisionModel.swift`, `DeviceLineModel.swift` |
| First Swift code, fault entry, the boot's ticks, the demonstrations | `Kernel/Core/Boot` | `KernelMain.swift`, `KernelFault.swift`, `BootTicks.swift`, `HeapDemonstration.swift`, `ThreadDemonstration.swift`, `DomainDemonstration.swift` |
| Threads, the scheduler, events | `Kernel/Core/Threads`, `Kernel/Support/Threads` | `Scheduler.swift`, `KernelThread.swift`, `Event.swift`, `RunQueue.swift`, `WaitQueue.swift` |
| Tasks: the executor, the clock, the runtime's C names | `Kernel/Core/Concurrency`, `Kernel/Support/Threads`, `Kernel/Support/Time`, `Kernel/Arch/aarch64/Timer` | `KernelExecutor.swift`, `KernelClock.swift`, `Task+KernelClock.swift`, `RuntimeSupport.swift`, `TaskSleepers.swift`, `CounterSpan.swift`, `Machine+Counter.swift` |
| Building the concurrency runtime | `Tools` | `build-concurrency.sh` |
| Boxes: the address space, entry to EL0 and back, calls, capabilities | `Kernel/Core/Domains`, `Kernel/Arch/aarch64/Box`, `Kernel/Arch/aarch64/Exceptions`, `Kernel/Support/Box` | `HardwareDomain.swift`, `BoxAddressSpace.swift`, `Machine+Box.swift`, `BoxEntry.S`, `TrapCall.swift`, `BoxException.swift` |
| Programs that run in boxes, the trap interface's header, the C start | `Programs`, `Kernel/Arch/aarch64/Box` | `box.ld`, `include/Trap.h`, `runtime/start.c`, `hello.c`, `bundle.S`, `BundledProgram.swift` |
| The C library: its build, its port, a program on it | `Tools`, `Programs/libc`, `Programs/standard` | `build-picolibc.sh`, `start.c`, `system.c`, `console.c`, `primes.c` |
| Typed domains: the thread, the arena, the routing, the services, the rules | `Kernel/Core/Domains`, `Kernel/someOS`, `Domains`, `Tools` | `TypedDomain.swift`, `TypedDomain+KernelEntry.swift`, `DomainArena.swift`, `DomainRegistry.swift`, `DomainServices.swift`, `Console.swift`, `Greeter/Greeter.swift`, `check-domain.sh` |
| Typed domains: faults contained, the resume point, the own-code stack, thread-local words | `Kernel/Core/Domains`, `Kernel/Core/Boot`, `Kernel/Arch/aarch64/Threads`, `Domains` | `OwnCode.swift`, `DomainFault.swift`, `KernelFault.swift`, `abandon.S`, `Machine+Abandon.swift`, `TypedDomain.swift`, `ContainmentDemonstration.swift`, `Faulter/Faulter.swift` |
| Typed domains: preemption, stop, restart and supervision | `Kernel/Arch/aarch64/Exceptions`, `Kernel/Core/Interrupts`, `Kernel/Core/Domains`, `Kernel/Support/Supervision`, `Kernel/Core/Boot`, `Domains` | `Vectors.S`, `InterruptPath.swift`, `KernelPreempted.swift`, `OwnCode.swift`, `TypedDomain.swift`, `Supervisor.swift`, `SupervisionState.swift`, `RestartBudget.swift`, `SupervisionDemonstration.swift`, `PlannedStop.swift`, `DomainStops/StopSweep.swift`, `Spinner/Spinner.swift`, `Counter/Counter.swift`, `Client/Client.swift` |
| Typed domains: slots, channels, moving capabilities | `Kernel/Support/Exchange`, `Kernel/Core/Domains`, `Kernel/someOS`, `Domains` | `SlotTable.swift`, `ChannelState.swift`, `Channel.swift`, `DomainRegistry.swift`, `Sender.swift`, `Receiver.swift`, `ChannelWait.swift`, `Transferable.swift`, `Ping/Ping.swift`, `Pong/Pong.swift` |
| Loading an ELF executable | `Kernel/Support/Box`, `Kernel/Core/Domains` | `ELFImage.swift`, `ELFSegment.swift`, `HardwareDomain.swift` |
| Thread stacks and the switch | `Kernel/Support/Threads`, `Kernel/Arch/aarch64/Threads` | `ThreadStackLayout.swift`, `ThreadStackRegion.swift`, `context.S`, `Machine+Threads.swift` |
| The heap, the runtime's allocation hooks | `Kernel/Support/Memory`, `Kernel/Core/Memory` | `Heap.swift`, `KernelHeap.swift`, `KernelHeap+RuntimeHooks.swift` |
| Whether an exception is being handled | `Kernel/Core/Interrupts` | `ExceptionContext.swift` |
| The root of hardware rights | `Kernel/Support/Authority` | `BootAuthority.swift` |
| Device tree reader | `Kernel/Support/DeviceTree` | `DeviceTree.swift` |
| Stopping the kernel | `Kernel/Core/Panic` | `Panic.swift` |
| Text and number output | `Kernel/Support/Formatting` | `ByteSink.swift` |
| Physical and virtual addresses, pages | `Kernel/Support/Memory` | `PhysicalAddress.swift`, `VirtualAddress.swift`, `PageGeometry.swift` |
| Page frames | `Kernel/Support/Memory`, `Kernel/Arch/aarch64/Memory` | `PageFrameAllocator.swift`, `PageFrameRun.swift`, `Machine+Memory.swift` |
| Host tests | `Tests/SupportTests`, `Tests/LibraryTests` | `Package.swift` |
| Boot test | `Tests/Boot` | `boot-test.sh`, `check-exception-log.sh`, `harness-self-test.sh` |
| Sources that must not compile, the exception paths' check, the build's own test | `Tests/Build` | `Rejected/`, `exception-paths.sh`, `build-system-test.sh` |
| Breakages the tests must notice, the tool that tries them, its own test | `Tests/Breakages`, `Tools`, `Tests/Build` | `check-breakages.py`, `breakages-test.py` |
| Mechanical checks | `Tests/Lint` | `source-checks.sh` |
