# Devices and driver domains

[Architecture](../ARCHITECTURE.md) · [Invariants](../INVARIANTS.md) · [Testing](../TESTING.md)

The kernel discovers devices and owns their register mappings, interrupt routes and
queue memory. A driver domain operates through the capabilities in its grant.
This permits the kernel to reset the device and recover its buffers after a domain ends.

- [Discovery](#who-owns-a-device) and [register access](#device-registers)
- [Driver lifetime](#driver-domains) and [page buffers](#page-buffers)
- [VirtIO queues](#virtio-devices) and [keyboard input](#keyboard-input)
- [Ethernet and the shared RX/TX interrupt](Networking.md)
- [Block storage](Storage.md#the-disk) and [display](Display.md)

The main entry points are [DeviceInventory](../../Kernel/Drivers/Discovery/DeviceInventory.swift),
[DeviceLine](../../Kernel/Core/Devices/DeviceLine.swift) and
[VirtioPort](../../Kernel/Core/Devices/VirtioPort.swift).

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
interrupt line, and the compiler checks it as any domain. The clock (`Domains/Drivers/Clock`) drives the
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
   `KernelClock.wakeDue` and `DomainClock.wakeDue`, and an armed line is marked fired and wakes its waiters. A level line the
   device still holds is taken again only when the driver's next `next()` enables it.
5. **Ends.** A domain's end forgets its waiting tasks on the line and disables it
   (`SlotContent.holderEnded`), on a slot lent to the next life too; closing the slot does the same
   and wakes the waiters. An interrupt that comes for a line nobody armed is dropped. The driver
   reads its device after every wake, since a wake may be for a cause it served already.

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

## Virtio devices

A device that writes memory on its own (DMA) writes wherever it is told. So the kernel keeps
everything that tells it where: a driver domain gives the device page buffers, and never names an
address. The entropy domain (`Domains/Drivers/Entropy`) drives QEMU's virtio entropy device so.

1. **Found at boot, in one pass.** QEMU's `virt` describes 32 virtio MMIO slots alike, empty or
   not, so `VirtioInventory` (`Kernel/Drivers/Virtio/`) claims every one, maps each window and
   reads its `MagicValue`, `Version` and `DeviceID` (virtio 1.3, 4.2.3.1.1). It keeps the first
   modern (version 2) network, entropy, block and GPU devices with their interrupt lines.
   The firmware profile retains the optional GPU and first [keyboard](Drivers.md#keyboard-input).
   Each retained device is a `VirtioDomainDevice`. Other slots remain claimed and idle.
   No search for one device can lose another's slot, whatever order QEMU's `-device` flags put
   them in. `VirtioDiscovery` (`Kernel/Core/Boot/`) reports the entropy, block and GPU locations. The console reports keyboard readiness separately.
   QEMU speaks the legacy transport unless the machine flags say
   `-global virtio-mmio.force-legacy=false`.
2. **The transport is the kernel's.** `VirtioPort` (`Kernel/Core/Devices/`) keeps the
   `VirtioTransport`, a page for each queue's rings and the device's line, adopted as a
   `DeviceLine`. It sets the device up (`VirtioTransport.bringUp`, virtio 1.3, 3.1.1 and 4.2.3.2):
   reset, `ACKNOWLEDGE`, `DRIVER`, the features the device offers of those its type lists
   (`VirtioDeviceType.acceptedFeatures`: `VIRTIO_F_VERSION_1` always, required; the block
   device's read-only and flush bits or the network device's required MAC bit), `FEATURES_OK` checked, then each queue selected, checked,
   sized and cleared over its page, and finally `DRIVER_OK`. The port keeps the features agreed.
   The transport restarts each `SplitQueue` in place when its base and size are unchanged.
   The queue writes the split rings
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

### Recovery example

The first entropy driver submits a page and faults before collecting it. The next
grant can be issued only after reset returns the page and restores the allowance.
The restarted driver submits three two-segment requests. The direct profile limits
the device to one page per 10 ms to exercise the interrupt wait. Disk and display
drivers use the same port lifetime rules.

## Keyboard input

`make run-keyboard` adds `virtio-keyboard-device` and opens a QEMU window. Give that
window focus to type. The [graphical terminal](Display.md#graphical-terminal) and the serial
terminal show the same prompt, echo and command results.
`make run-uefi` keeps the headless serial configuration. Both use the same kernel.

1. `VirtioInventory` scans the firmware device tree. Device ID 18 covers keyboards and
   pointing devices. After reset and feature negotiation, `VirtioTransport.inputKind`
   selects the `EV_KEY` bitmap and checks for Enter, A and Space before retaining the
   first matching keyboard. The [graphics profile](Graphics.md#pointer-and-keyboard)
   also retains the first pointer with a left button and a complete relative or absolute
   axis pair. Absolute axes require increasing signed limits from `ABS_INFO`.
   The probe leaves the transport reset (VirtIO 1.3, section 5.8).
2. The [interactive profile](../../System/Profiles/Interactive.swift) passes the optional
   device to [KeyboardInput](../../System/Sessions/KeyboardInput.swift), which starts a
   supervised `Keyboard` domain. Each lifetime receives a
   fresh device capability, a 32-page allowance and a typed output channel. The driver
   posts 32 writable buffers to queue zero before reporting readiness. Each exposes
   eight bytes of one page. This costs 128 KiB for the buffers, but lets the existing
   queue code transfer and reclaim each page independently. Key and synchronization
   events require separate buffers.
3. The domain waits for completions in QEMU submission order. Only complete records
   reach `USKeyboard`. It decodes little-endian [evdev key events](https://docs.kernel.org/input/event-codes.html#ev-key),
   tracks both Shift keys and Caps Lock, and maps US printable keys, Backspace and
   Enter to ASCII. Control with C or D sends the byte a terminal would, once however long
   the key is held. Other Control, Alt and Meta combinations have no bindings. The buffer
   returns to the device before the driver waits for space on the console channel.
4. `ShellHost` alternates the preferred input source for each byte, 128 bytes a turn. Both
   sources feed one [typeahead](Domains.md#input-and-control-keys), and from there the
   [line editor](../../Libraries/ShellSyntax/ConsoleLine.swift) of Shell or of the program in
   front. A missing keyboard adds no delay. If the driver fails to report readiness within one second, the
   serial prompt proceeds. The keyboard may join later. Each replacement receiver
   discards bytes until its own readiness event. Once the sender closes, even
   previously queued bytes from that life are ignored. The initial summary stays
   unchanged. A setup failure or permanent exit during startup is reported separately.

There is no hotplug, LED feedback or software repeat timer. Device-supplied repeats
are accepted. QEMU may drop events if all receive buffers are busy.

## Current constraints

| Design choice | When to revisit it |
| --- | --- |
| A device line has one holder; every waiter wakes at an interrupt, and the first to take it wins. | Lines shared between devices or drivers. |
| A page buffer is one contiguous run of frames, zeroed whole when taken; an allowance is a fixed number of pages, set by the grant. | A buffer larger than any free run, or an allowance that grows. |
| Virtio: the modern MMIO transport only, [two queues for Ethernet](Networking.md) and queue 0 elsewhere, split rings, a request a chain of at most 4 buffers and 8 segments with no indirect descriptors, the features each device type lists and no others, one device of each type except for separate keyboard and pointer ports, 32- and 64-bit configuration reads through the domain API. The kernel probes input devices using byte fields. Coherent DMA at physical addresses, no IOMMU; the ring barriers are `DMB ISH`, which suits QEMU's devices, running on the host's cores. | A device with more than one queue pair, indirect descriptors, a device behind an IOMMU or one outside the inner shareable domain. |
| A virtio request whose domain drops it, or is cancelled while it waits, stays with the device until the device's slot closes and the device is reset, at the latest when its life ends, since a driver's next life starts on a fresh grant. | Taking back one abandoned request without resetting the device (`VIRTIO_F_RING_RESET`). |
| The PL011 driver polls and leaves the baud rate alone. The console owns the port. | A real UART or a separate input service. |
| Word registers are 32 bits wide. Packed input configuration fields use checked byte access. | The first 64-bit register. |
| Nothing ties a `Register` to the lifetime of its `MMIORegion`. | When a region can be unmapped or a driver torn down. |
| `MMIORegion(identityMapped:)` trusts its caller to have mapped the addresses; two files may call it. | A driver whose registers are mapped elsewhere than at their own address. |

## Verification

Run `make test-keyboard` for key events, device selection and serial fallback.
`make test-boot` covers clock and entropy driver restarts. `make test-short-replies`
checks how disk and GPU drivers handle partial responses. The host tests exercise
the device-line state machine independently of QEMU.
