# Ethernet on VirtIO MMIO

[Architecture](../ARCHITECTURE.md) · [Drivers](Drivers.md) · [Domains](Domains.md)

The direct network self-test starts one optional interface and a test peer. It handles
Ethernet frames only. Regular direct and EFI profiles require no network device.
Run `make test-net` to boot twice with different device orders and MAC addresses.

## From the device tree to a frame

1. [VirtioInventory](../../Kernel/Drivers/Virtio/VirtioInventory.swift) retains the
   first modern device with ID 1. [VirtioTransport](../../Kernel/Drivers/Virtio/VirtioTransport.swift)
   resets it and negotiates VERSION_1 and NET_F_MAC once for the pair. It reads six
   bytes between matching configuration generations, with at most 16 attempts.
   Receive queue 0 and transmit queue 1 have independent sizes and ring pages.
   DRIVER_OK follows both QueueReady writes. A partial failure resets the device
   before any ring memory is returned. A restart clears the indices and chain masks
   in place when the negotiated sizes and addresses are unchanged.
2. [VirtioPort](../../Kernel/Core/Devices/VirtioPort.swift) owns the rings, interrupt
   line and request numbers. [DomainServices](../../Kernel/Core/Domains/DomainServices+Virtio.swift)
   checks the holder, bounds and selected direction. RX exposes a whole page to the
   device, so even a used length clamped to the page size exceeds the frame limit.
   TX exposes only the initialized header and frame. Attachments are refused.
3. [VirtioSubmission](../../Kernel/Support/Virtio/VirtioSubmission.swift) matches an
   outstanding head within one queue. A zero-byte TX result completes the request.
   The head can then be reused while the old result awaits collection. A scan
   acknowledges the shared cause before draining both used rings, and wakes peers
   if it found work ahead of IRQ delivery. Registering a wait rechecks the request
   number under the kernel lock. Cancellation leaves its page with the port.
4. [NetworkDevice](../../Domains/NetworkDevice/NetworkDevice.swift) moves the device
   into an [actor](../../Domains/NetworkDevice/Adapter.swift) in its own arena.
   Eight receive tasks each await one slot independently. The root handles a single
   TX at a time, so receipts follow submission order even when no receiver wakes.
   [NetworkLink](../../Protocols/NetworkLink/LinkFrame.swift) transfers a message page
   and a checked range. Read the readiness report first and one receipt per TX.
   Closing the TX sender ends the service. A supervisor issues fresh channels on restart.

## Memory and overload

The port retains two 4 KiB ring pages across restarts. A driver's fixed DMA budget is
eight RX pages and one TX page. The delivery allowance covers four more pages,
including those held by the client. A full delivery channel accounts for all four,
so a successful allocation always has room. The test client has one TX message page.
At most 16 pages (64 KiB) cover these rings and buffers for one live pair of domains.
A prior peer retaining a frame has its own delivery allowance. Arena and thread stacks are
separate. Each page buffer uses one capability slot, including during DMA.

A receive copies at most 1514 bytes into a newly zeroed message page and immediately
reposts the DMA page, including on an invalid frame or exhausted allowance. This
keeps the previous packet's tail private. Transmit copies in the other direction,
prefixes 12 zero bytes and releases the message before submitting the DMA page.
Revisit these copies after measuring their cost.

## QEMU compatibility and verification

VirtIO 1.3 §5.1.6.4.1 requires a receive count of one without MRG_RXBUF.
With QEMU 11.1.4 and the datagram backend, the two count bytes at offsets 10 and 11
remained untouched on every tested receive. The [codec](../../Libraries/Ethernet/VirtioNetHeader.swift)
writes a marker before each submission. This single-descriptor profile accepts
one or the unchanged marker, rejects an explicit zero and other counts, and reports
the number of unchanged fields. The Ethernet header still begins at offset 12.

[NetworkDemonstration](../../Kernel/Core/Boot/NetworkDemonstration.swift) first
withholds the second ring page to check partial setup cleanup, then stops the
driver with outstanding RX. The next life faults after TX publication. A copy
retained over reset belongs to the old delivery account until released.
[NetworkProbe](../../Domains/NetworkProbe/NetworkProbe.swift) and the independent
[host peer](../../Tests/Network/wire.py) check the restarted service. The guest
transmits before receiving any packet in that life. The peer sends 256 numbered
requests individually. The next RX can precede the previous TX receipt, so the client
checks each TX number exactly and permits one RX ahead until the final totals.
The first 16 are long and the next 16 short to force page reuse.
The kernel verifies the returned DMA page numbers while the client checks the copied
bytes and zeroed tails. Eight more arrive with consumption paused, filling four
slots and dropping four frames. A TX during overload and a final exchange after
draining prove progress. Both boots require a clean exception log with precisely
one contained fault. Logs are under `build/selftest-net/wire-{0,1}/`.

The datagrams use ephemeral loopback ports and carry raw Ethernet II without FCS.
Serial transports phase markers and diagnostics. There is no IP, forwarding, LAN
access, offload, link-state control, or support for noncoherent physical hardware.
