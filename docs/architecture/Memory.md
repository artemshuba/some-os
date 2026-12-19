# Memory management

[Architecture](../ARCHITECTURE.md) · [Invariants](../INVARIANTS.md) · [Testing](../TESTING.md)

The boot stub creates the first translation tables. Swift then adopts physical RAM,
maps device registers and transfers the allocator to the kernel heap.

- [Memory map](#the-memory-map) and [translation tables](#translation)
- [Kernel heap](#the-heap) and allocation contexts
- [Thread stacks](Scheduling.md#threads) and [EL0 mappings](Domains.md#hardware-domains)

Read [the board layout](../../Kernel/Platforms/QEMUVirt/memory-map.ld),
[the linker script](../../Kernel/Arch/aarch64/Boot/kernel.ld) and
[Machine+Memory.swift](../../Kernel/Arch/aarch64/Memory/Machine+Memory.swift) in that order.

## The memory map

`Kernel/Arch/aarch64/Boot/kernel.ld` lays out the sections and includes the board's
`Kernel/Platforms/QEMUVirt/memory-map.ld`, which says where RAM starts and where the kernel is
linked. Together they decide every address. `Machine/MemoryMap.swift` is the only
Swift file that reads them, through the 64-bit words that `Machine/cpu.S` stores as data. The
kernel maps everything at its own address, so every address below is both physical and virtual,
and nothing is relocated. This diagram shows direct boot. The [EFI profile](Boot.md#firmware-handoff-v1)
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
               .boot_tables  13 pages for direct boot, 17 for EFI, including early mappings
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
- **The boot tables.** `kernel.ld` limits the image through the last fault stack to 4 MiB.
  `boot.S` fills one table at each of levels 0 through 2, then one contiguous level 3 table per
  occupied 2 MiB span. An image ending exactly at 0x40400000 needs only the first leaf.
  The page number relative to the image indexes the combined array of leaf entries.
  The tree window has its own level 2 block. Stack guards stay invalid. The linker publishes
  the number of tables in use to `BootTablePool` and reserves at least two more for the console.
- **Direct-boot free RAM** is mapped by `adoptMemory` in the largest blocks that fit: pages up to the next
  2 MiB boundary in the image's own level 3 table, then 2 MiB blocks; with 128 MiB it needs no new
  table.
- **Later mappings** go through `TranslationTables.map` in `Support`, over the live tables read in
  place (`IdentityTableMemory`), with new tables from the pool (`BootTablePool`) until memory is
  adopted and from the page frames after. A new table is
  filled before it is linked, the writes end with `dsb ish; isb` (`arch_synchronize_tables`), and
  existing valid kernel entries remain unchanged. The kernel's fixed mappings therefore
  require no subsequent TLB invalidation. [Hardware domains](Domains.md#hardware-domains)
  manage their own translation tables and invalidate entries on teardown.
- **The audit.** `Machine.verifyStartState` reads `SCTLR_EL1` and `TCR_EL1`, then walks the live
  tables with the host-tested decoder. Every page of code, constants, data and stacks must translate
  to itself with the linked permissions, the window as a level 2 block of constants, and all guards must
  be unmapped. A bit `boot.S` and `Support` disagree about stops the boot with a named panic.

## The heap

Swift allocates through three C functions, and the kernel defines them, in
`Kernel/Core/Memory/KernelHeap+RuntimeHooks.swift` and nowhere else in the kernel (`make lint` checks
it, and that only they call `KernelHeap.allocate` and `deallocate`): `posix_memalign`, which the runtime calls
for every object and every array, dictionary or set storage; `free`, called with no size when the
last reference goes; and `arc4random_buf`, the hash seed, which writes constant bytes so iteration
order is the same on every boot. Kernel code never calls them: it writes Swift.

- **`BlockHeap`, in `Support`,** is a first-fit heap over memory it is given, and is tested on the host.
  Because `free` gets no size, every block carries a 16-byte header: its size, with bit 0 for "in
  use", and a check word, the header's own address exclusive-or a constant. Blocks are multiples of
  16 bytes, at least 32. One free list, in address order, runs through the free blocks' first
  payload word. Allocation takes the first block that fits, places an aligned payload so that the
  gap in front is zero or a whole free block, and splits off a tail of 32 bytes or more. Freeing
  checks the header, so a double free or a foreign pointer traps instead of corrupting the list,
  and merges with the free blocks it touches. It knows nothing of page frames, so a Swift program in
  a box is compiled with the same blocks, over pages the kernel maps for it
  ([application runtime](Domains.md#swift-application-runtime)).
- **`Heap`, in `Support`,** puts regions under the blocks. Each starts with a 32-byte header that
  records its page frames, so blocks of two regions never touch, and `end` gives the frames back.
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
  `posix_memalign`, `free`, the scheduler (see [Threads](Scheduling.md#threads)), or a function that calls through a
  register.
- **Why the boot claims every device before the heap starts.** The heap's state takes
  `KernelMemory` whole, the mapper with it, and getting it back out would need a way to lend it
  that nothing has needed yet. The kernel lock serializes access to the heap and its mapper.

## Current constraints

| Design choice | When to revisit it |
| --- | --- |
| All free RAM is mapped at once, so a wild pointer into a free frame does not fault. | When mapping frames only while they are allocated is worth table changes, and TLB maintenance, on every allocation. |
| The frame allocator scans its bitmap first fit, word by word: no free lists, no buddy system. | Allocations that need to be fast, or memory far larger than QEMU's. |
| The heap is first fit over one address-ordered free list, linear in the number of free blocks. | A profile says allocation matters: size classes then. |
| The kernel heap keeps its regions for reuse. A domain returns its arena's frames on teardown. | [Measure retention](../TESTING.md#kernel-heap-retention) if a buffer that used to fit runs short of frames after a burst. Check whether live bytes returned to baseline and whether repeating the burst requires new regions. |
| The kernel lock also protects the kernel heap. Its hooks refuse exception context. | Measurements show the heap needs its own lock. |
| Out of memory is a panic, for Swift's implicit allocations and every other. | A subsystem that wants an allocation that can fail. |
| The hash seed is constant. | Untrusted keys in a kernel dictionary. |
| Only the first memory node is used, and the window and the image are carved out of it as one stretch with anything between them. | A board with several memory banks or reserved regions. |
| No kernel mapping is ever removed or changed, so the kernel's tree needs no TLB maintenance; a box's tree is never changed either, only dropped whole with its identifier's TLB entries. | An unmap within a live box, such as `munmap`. |
| Table writes are ordered for the walker only by the final `dsb ish`; no barrier between filling a new table and linking it. | Real hardware that walks speculatively; QEMU walks only on a miss. |

## Verification

`make test-memory` exercises alternate memory sizes. `make test-uefi-kernel`
checks that the kernel respects reserved regions in the firmware map. Run
`make test-exception-migration` when changing how allocation checks determine
the current core and execution context.
