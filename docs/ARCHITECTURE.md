# SwiftOS Architecture

The design of what is built, and where to find it. `VISION.md` says where the system is going;
this file follows the code and changes in the same commit as the code. Last updated: 2026-12-12.

Hardware facts cite the source that was read: QEMU's files at tag `v11.1.4`, and the PL011 manual
(Arm DDI 0183G). The code carries the same citation beside each constant.

## What exists

The kernel boots on QEMU's `virt` machine, prints two lines from Swift on the serial port and
powers the machine off:

```
SwiftOS: running on aarch64 at EL1, kernel image 0x…..<0x…, boot stack 0x…..<0x…
SwiftOS: BOOT PASS
```

One CPU runs with interrupts masked from the first instruction to the last. There are no
exception vectors, no device tree parsing, no MMU, no heap and no threads.

## The boot path

1. **QEMU is the bootloader.** `make run` gives QEMU the kernel as an ELF file. QEMU treats an
   ELF as a bare-metal image (`hw/arm/boot.c`, `arm_setup_direct_kernel_boot`): it copies each
   segment to its address, writes a device tree blob at the start of RAM, and sets the program
   counter to the ELF's entry point. It passes nothing in registers (`hw/arm/boot.c`,
   `do_cpu_reset`).
2. **The state the CPU starts in.** AArch64 at EL1, because `virt` has no EL2 and no EL3 by
   default (`target/arm/cpu.c`, `arm_cpu_reset_hold`); the MMU off; interrupts masked; floating
   point and SIMD instructions trapping (`target/arm/helper.c`, `cpacr_reset`); no stack.
3. **`_start`, in `Kernel/Arch/aarch64/Boot/boot.S`,** does the five things Swift code assumes
   already hold:
   1. masks every interrupt class;
   2. lets floating point and SIMD instructions run, because compiled Swift uses SIMD registers
      in ordinary code;
   3. points the stack pointer at the top of the boot stack;
   4. zeroes `.bss`;
   5. clears the frame pointer and the link register, and calls `kernelMain`.
4. **`kernelMain`, in `Kernel/Core/Boot/KernelMain.swift`,** is the first Swift code. It opens
   the early console, asks `Machine` to verify the start state (EL1), prints the banner, whose
   machine part `Machine` writes, prints the pass marker, and asks `Machine` to power off.
5. **One character's way out.** `console.write("…")` is `ByteSink`'s formatting in `Support`. It
   calls `PL011.write`, which puts a carriage return before a line feed, then `PL011.transmit`,
   which waits while the flag register says the transmit queue is full. The byte goes through
   `Register<Data>.store`: one volatile 32-bit store to `0x0900_0000`. QEMU's model of the port
   puts it on the terminal.
6. **Powering off.** `Machine.powerOff` makes the PSCI call `SYSTEM_OFF`: function number
   `0x8400_0008` in `x0`, then `hvc #0`. QEMU serves the call itself (`target/arm/tcg/psci.c`,
   `arm_handle_psci_call`) and exits with status 0. If the call returns, the CPU halts.
7. **`panic`, in `Kernel/Core/Panic/Panic.swift`,** is the one way the kernel stops on an error.
   It takes a second owner of the console, prints
   `SwiftOS: PANIC: <reason> (<file>:<line>)`, and powers off.

## The memory map

`Kernel/Arch/aarch64/Boot/kernel.ld` decides every address. `Machine/MemoryMap.swift` is the only
Swift file that reads them, through four 64-bit words that `Machine/cpu.S` stores as data. The
MMU is off, so every address below is a physical address and nothing is relocated.

```
0x0000_0000  flash, unused                                   QEMU docs/system/arm/virt.rst
0x0900_0000  PL011 serial port, 4 KiB: the early console     QEMU hw/arm/virt.c, base_memmap
0x4000_0000  RAM_BASE; QEMU writes the device tree blob here, 1 MiB at most
0x4010_0000  unused: room for a larger blob
0x4020_0000  KERNEL_BASE = __kernel_start = _start
               .text    the entry stub first, then the compiler's C routines, then Swift
               .rodata  constants, the four linker addresses, .swift_modhash   (new page)
               .data    initialized data; empty today                          (new page)
               .got     the addresses of the C globals Swift reads
               .bss     __bss_start ..< __bss_end; empty today
               .stack   __stack_bottom ..< __stack_top, 64 KiB, grows down
             __kernel_end
0x4800_0000  end of RAM with -m 128M
```

- **Why 2 MiB above the start of RAM.** QEMU's device tree blob is 1 MiB, and QEMU silently
  leaves it out when the kernel starts less than that above the start of RAM. The comment in
  `kernel.ld` cites the code. The second MiB is slack, and puts the kernel on a 2 MiB boundary
  that one page-table block can map.
- **Code, read-only data and data each start on a page,** so they can get different permissions
  when the MMU is turned on. Until then nothing enforces a permission.
- **`.got` sits with the writable data** because the linker marks it writable. Nothing writes it
  at run time.
- **Nothing guards the stack.** It lies above `.bss`, and an overflow overwrites `.bss` without a
  fault.

## The seam under `Core`

`Core` is written so that a second bottom layer, the hosted one, can stand under it. This is all
it uses from below:

| `Core` uses | Module | On the machine |
| --- | --- | --- |
| `EarlyConsole.open()`, giving a `ByteSink` | `Drivers` | the PL011 at a fixed address |
| `EarlyConsole.stealForPanic()` | `Drivers` | the same port, a second owner |
| `Machine.verifyStartState()` | `Arch` | checks for EL1 |
| `Machine.writeDescription(to:)` | `Arch` | architecture, level, image, stack |
| `Machine.powerOff()` | `Arch` | PSCI `SYSTEM_OFF` |
| `Machine.halt()` | `Arch` | masks interrupts and waits |

The bottom layer calls one symbol: `kernelMain`, C calling convention, no arguments, never
returns.

- `Core` names no bottom-layer type and holds no machine concept: no exception level, no linker
  address, no register. It holds the console as an inferred type and uses it only as a
  `ByteSink`. `make lint` checks this.
- An error the bottom layer reports to `Core` has `reason: StaticString`, so `Core` can pass it
  to `panic` without knowing its type.
- This is six functions and not a protocol on purpose. The protocol is designed when the hosted
  track starts and the interface covers memory, time and threads.

## Modules and the build

- **Each layer is one Swift module:** `Support` imports nothing, `Arch` and `Drivers` import
  `Support`, `Core` imports all three. Each is compiled with only its dependencies on its search
  path.
- **Embedded Swift generates all code in the last step.** `Support`, `Arch` and `Drivers` are
  emitted as module files only. `Core` is compiled last into the one Swift object, which then
  holds the code of all four modules and of the standard library parts they use.
- **The link** takes that object and the three assembly objects, with no C library and no
  tolerance for an undefined symbol.
- **Each build step also depends on a list of its tool, flags and inputs** in
  `build/input-lists/`, rewritten only when the list changes. A deleted source or a changed flag
  therefore rebuilds the step, which fails if a deleted file was needed, instead of leaving the
  old output looking up to date. `make test-build-system` checks this. make 3.81 compares times
  to the whole second, so a change made in the same second as the last build is not seen: a
  script waits one second after a build before it changes anything.
- **The compiler expects three C functions:** `memset`, `memcpy` and `memmove`. They are in
  `Runtime/CompilerRuntime.S`, in assembly, a byte at a time, because a loop written in Swift
  would be compiled into a call to the function being written. The allocation functions are
  absent on purpose: an allocation neither compiles nor links.

## Device registers

- **`MMIORegion`** is the right to touch one device's registers: a range of physical addresses
  that cannot be copied. A driver consumes it, so two drivers cannot own one device.
- **`Register<Value>`** is one 32-bit register that can only be loaded and stored. Its two
  methods are the only code in the kernel that turns a number into a memory access. Only an
  `MMIORegion` makes a register, after checking that it lies inside the region and is aligned.
- **`RegisterValue`** gives a register's bits their meaning. Each register of a driver has its
  own type, so storing one register's bits into another does not compile.
- **A driver holds offsets and bits, never an address.** `EarlyConsole.swift` is the only file
  with a device address.

## What is assumed before the device tree is read

Three facts are constants instead of discovered values, each cited where it is defined:

- where RAM starts (`kernel.ld`), because the kernel must be linked somewhere;
- the early console's address (`EarlyConsole.swift`);
- that PSCI is called through `hvc` (`PSCI.swift`).

The last two exist because `panic` must work before and while the device tree is parsed.

## How a boot is judged

`Tests/Boot/boot-test.sh` runs QEMU under a timeout and names the outcome:

| Outcome | Meaning |
| --- | --- |
| `pass` | QEMU exited by itself, a line is exactly `SwiftOS: BOOT PASS`, and `SwiftOS: PANIC: ` appears nowhere. |
| `panic` | QEMU exited by itself and `SwiftOS: PANIC: ` appears anywhere, at the start of a line or not. |
| `hang` | The timeout ended QEMU. |
| `qemu-error` | QEMU exited by itself with a failure status. |
| `no-marker` | QEMU exited by itself with neither line. |

`make test` also builds a kernel that panics on purpose and one that halts on purpose, to show
that the harness tells each from a pass, and accepts each only for its deliberate cause:

- the panic must give the reason `deliberate panic for the boot test`, whatever line it is on;
- the hang must print the banner line, then neither the pass marker nor the panic prefix, and take
  no exception at all, so a fault that hangs for want of exception vectors does not count.

`check-exception-log.sh` reads QEMU's log: after a pass or the deliberate panic the only exception
must be the power-off call, and after the deliberate hang the log must be empty.

The serial output is judged as bytes, whatever the locale, so a byte that is not UTF-8 cannot hide
a panic behind it. `make test` first runs `harness-self-test.sh`, which feeds the boot test chosen
output through a fake QEMU and checks that every outcome above, and every requirement, is told
apart.

## Left simple on purpose

| What | When it starts to matter |
| --- | --- |
| No exception vectors: a fault or a Swift trap hangs, and only the timeout and QEMU's log show it. | The next milestone; it is its first item. |
| `panic` assumes one CPU with interrupts masked. | When interrupts are unmasked, or a second CPU starts. |
| The PL011 driver only transmits, sets no baud rate, and brings the port up with two stores, not the manual's full sequence. | On real hardware, and when the driver is discovered from the device tree. |
| A register's direction is not in its type, and all registers are 32 bits wide. | The interrupt controller's write-one-to-clear registers; the first 64-bit register. |
| Nothing ties a `Register` to the lifetime of its `MMIORegion`. | When a region can be unmapped or a driver torn down. |
| No stack guard, and the stack does not start on a page. | When the MMU is on. |
| One build configuration, `-Osize -g`. | When stepping through optimized code becomes painful. |
| `memset`, `memcpy`, `memmove` and the `.bss` loop have never run with real work. | The first global variable or large value copy; it lands with a boot self-test of them. |

## Where is X

| Concern | Folder | Entry file |
| --- | --- | --- |
| Build and every entry point | repository root | `Makefile` |
| Memory map | `Kernel/Arch/aarch64/Boot`, `Machine` | `kernel.ld`, `MemoryMap.swift` |
| Entry from reset | `Kernel/Arch/aarch64/Boot` | `boot.S` |
| The machine as `Core` sees it | `Kernel/Arch/aarch64/Machine` | `Machine.swift` |
| CPU operations in assembly | `Kernel/Arch/aarch64/Machine`, `include` | `cpu.S`, `ArchAssembly.h` |
| Power off, firmware calls | `Kernel/Arch/aarch64/Machine` | `PSCI.swift` |
| Symbols the compiler expects | `Kernel/Arch/aarch64/Runtime` | `CompilerRuntime.S` |
| Device registers | `Kernel/Drivers/MMIO` | `MMIORegion.swift` |
| Console | `Kernel/Drivers/Serial` | `EarlyConsole.swift`, `PL011.swift` |
| First Swift code | `Kernel/Core/Boot` | `KernelMain.swift` |
| Stopping the kernel | `Kernel/Core/Panic` | `Panic.swift` |
| Text and number output | `Kernel/Support/Formatting` | `ByteSink.swift` |
| Physical addresses | `Kernel/Support/Memory` | `PhysicalAddress.swift` |
| Host tests | `Tests/SupportTests` | `Package.swift` |
| Boot test | `Tests/Boot` | `boot-test.sh`, `check-exception-log.sh`, `harness-self-test.sh` |
| Sources that must not compile, the build's own test | `Tests/Build` | `AllocatesOnHeap.swift`, `build-system-test.sh` |
| Mechanical checks | `Tests/Lint` | `source-checks.sh` |
