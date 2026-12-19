# Ethernet and IPv4 on VirtIO MMIO

[Architecture](../ARCHITECTURE.md) · [Drivers](Drivers.md) · [Domains](Domains.md)

The direct network self-test starts one optional interface and a test peer. It checks
the Ethernet link and then connects the IPv4 service. Regular direct and EFI profiles
require no network device.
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
4. [NetworkDevice](../../Domains/Drivers/NetworkDevice/NetworkDevice.swift) moves the device
   into an [actor](../../Domains/Drivers/NetworkDevice/Adapter.swift) in its own arena.
   Eight receive tasks each await one slot independently. The root handles a single
   TX at a time, so receipts follow submission order even when no receiver wakes.
   [NetworkLink](../../Protocols/NetworkLink/LinkFrame.swift) transfers a message page
   and a checked range. Read the readiness report first and one receipt per TX.
   Closing the TX sender ends the service. Closing just the RX receiver leaves TX usable.
   The adapter continues collecting and reposting RX, counts these frames as dropped
   and skips delivery allocation once it sees the closed endpoint. A supervisor issues
   fresh channels on restart.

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

[NetworkDemonstration](../../Tests/Guest/Boot/Network/NetworkDemonstration.swift) first
withholds the second ring page to check partial setup cleanup, then stops the
driver with outstanding RX. The next life faults after TX publication. A copy
retained over reset belongs to the old delivery account until released.
[NetworkProbe](../../Tests/Guest/Domains/NetworkProbe/NetworkProbe.swift) and the independent
[host peer](../../Tests/Network/wire.py) check the restarted service. The guest
transmits before receiving any packet in that life. The peer sends 256 numbered
requests individually. The next RX can precede the previous TX receipt, so the client
checks each TX number exactly and permits one RX ahead until the final totals.
The first 16 are long and the next 16 short to force page reuse.
Before overload the kernel checks that a short packet used the first request's
DMA page while the client retained its copy. The client checks the copied bytes
and zeroed tails. Eight more arrive with consumption paused, filling four
slots and dropping four frames. A TX during overload and a final exchange after
draining prove progress. The client then closes just RX. The peer sends eight frames
and, once all eight slots are waiting again, one more. TX still completes, all nine
drops are counted, and the peer drains the socket after QEMU exits to check for
duplicates. Both boots require a clean exception log with precisely
one contained fault. Logs are under `build/selftest-net/wire-{0,1}/`.

The datagrams use ephemeral loopback ports and carry raw Ethernet II without FCS.
Serial transports phase markers and diagnostics. There is no forwarding, LAN
access, offload, link-state control, or support for noncoherent physical hardware.

## IPv4 library

[IPv4Interface](../../Libraries/IPv4/IPv4Interface.swift) is a noncopyable value for one
statically configured interface. It accepts ARP and IPv4 payloads through a span,
answers ICMP Echo and receives and sends UDP. The caller supplies monotonic time
and a 1500-byte output span. The library rejects fragments and ignores IP options.
It neither owns the link nor reads the clock.

Check the frame range and destination before passing the bytes after the 14-byte
Ethernet header to the interface. Use the EtherType for `LinkProtocol` and the
destination's group bit for `groupAddressed`. Received UDP ranges are relative to
the IP packet. Keep the input page until the consumer has finished with the bytes.
An outgoing `Transmission` describes just the packet. The caller writes the link
header and zero-pads short frames to 60 bytes before submitting them.

After each receive, send or deadline, take `nextTransmission` until it returns nil
and schedule the next wake-up from `nextDeadline`. Unresolved neighbors hold one
packet each, the latest. An expired address can be learned again from a request
to this interface or during a new resolution. An unsolicited reply cannot revive it.

Run `make test-host FILTER=IPv4Tests` for controlled time and packet tests, including
the [Ethernet boundary](../../Tests/LibraryTests/IPv4/EthernetBoundaryTests.swift).

## TCP library

[ConnectionTable](../../Libraries/TCP/Table/ConnectionTable.swift) holds the TCP connections of one
address, without a clock or a link. It finds the connection of a segment, opens one for a SYN to a
listening port and answers what belongs to none with a reset. No service uses the library yet.

Each [Connection](../../Libraries/TCP/Connection/Connection.swift) goes through the states of RFC 9293
from the answer to a SYN to TIME-WAIT. Its
[SendStream](../../Libraries/TCP/Connection/SendStream.swift) keeps written bytes until the peer
acknowledges them, and sends them again when it does not. Its
[ReceiveStream](../../Libraries/TCP/Connection/ReceiveStream.swift) puts what comes in order, keeps it
until it is read and decides what the peer has to be told.

The layer below verifies the checksum, which covers the IP addresses, before it parses a
[SegmentHeader](../../Libraries/TCP/Segments/SegmentHeader.swift), and fills it in after a segment
leaves. Give the table every segment that has come, then take `nextSegment` until it returns nil and
schedule the next wake-up from `nextDeadline`. A segment that was taken counts as sent. `nextChange`
names the connections that need their owner, and each is the owner's until `release`.

- **Losses.** The wait for an answer follows RFC 6298: one second at least, doubled each time up to 60.
  Three duplicate acknowledgments repair a loss sooner (RFC 5681 and 6582). The first retry deadline
  at or after 100 seconds of silence ends the connection (123 seconds for an initial one-second
  timeout). Up to four ranges past a gap are kept, and each segment past it is answered, so that
  the peer sees the loss.
- **Congestion.** With a 1460-byte MSS a connection begins with three full segments under way
  and grows by slow start and congestion avoidance. There is no selective acknowledgment and no window scaling.
- **Closed windows.** A probe goes after the same growing waits. A peer that answers may keep its window
  closed for as long as it likes.
- **Places.** A connection takes its buffers with its place, since a window once offered is not taken
  back. A SYN without a place is dropped. At most half of the places wait for an answer to the SYN by
  default, and one that gets none after five retries is free again. A released connection in TIME-WAIT
  gives its buffers back and leaves a record. The oldest record makes room for a new one.
  Expiry precedes lookup even when a receive batch runs before the timer. Only a repeat of the
  original FIN extends the wait. Releasing unread data sends a reset even if the data carried FIN.
- **Cost.** A keyed hash finds a connection and a heap the next deadline, so neither grows with the
  number of connections as a search would. Connections take turns to send, one segment each.
- **Initial numbers.** They follow a clock of 4 µs and SipHash-2-4 over both ends (RFC 6528). The
  16-byte key comes from outside and must be random. The library has no source for one.
- **Segment size.** The smaller of the peer's MSS and the local limit caps every data segment. A missing
  or zero MSS selects the 536-byte IPv4 default.
- **Windows.** The receive window never shrinks and grows by a full segment or half the buffer.
  Short segments wait while data is under way, unless `delaysSmallSegments` is off or the stream ends.
- **Segments that do not fit.** At most they have the peer told where the connection stands. Only
  a reset at the exact number expected ends an established connection. Answers to segments without
  data are 500 ms apart at least.
- **Departures from RFC 9293.** An MSS below 28 bytes counts as 28, so that a peer cannot have every
  byte sent in a packet of its own. A pure acknowledgment right at the window's end is taken, since a
  peer that has filled the window sends no other. A repeated SYN has the SYN sent again in the answer.
  Urgent data is read as ordinary data. There is no active open.
- **Limits chosen here.** FIN-WAIT-2 ends with a reset after 60 seconds without a segment, and TIME-WAIT
  lasts 60 seconds instead of four minutes. A SYN is given up on after about a minute, not the three
  that RFC 9293 asks for.

Run `make test-host FILTER=TCPTests` for the tests. In the
[network model](../../Tests/LibraryTests/TCP/NetworkModel.swift), two connections exchange streams while
segments are lost, repeated and reordered, the same way for the same seed. In the others, a
[peer](../../Tests/LibraryTests/TCP/SampleSegment.swift) builds segments without the library, and
the sequence numbers pass 2³² in every exchange. Several cases follow the conformance tests of
[gVisor](https://github.com/google/gvisor/tree/master/test/packetimpact/tests) (Apache License 2.0).

## IPv4 service

[IPv4Life](../../Tests/Guest/Boot/Network/IPv4Life.swift) wires a fresh driver to
[NetworkService](../../Domains/Services/NetworkService/NetworkService.swift) on the same
two queues after the Ethernet tests. The grant supplies 10.0.2.15/24 with gateway
10.0.2.2. The driver's first report supplies the MAC. The service receives four
message pages at most and owns an allowance for one TX page. It waits for the
driver's receipt before sending again. Only the driver has the device capability.

A capacity-one channel supplies nondecreasing nanosecond samples. The service
sleeps waiting for a sample, handles due retries even without input, processes up
to four queued frames and acknowledges the batch with cumulative counters. The
next sample can then be sent. This bounds the work per wake and adds up to one
sampling interval of input latency on an idle link. The test profile wakes the
publisher once per scheduler tick. It controls protocol time independently of
the rate at which QEMU runs. Normal boots have no clock publisher or network service.

[NetworkStack](../../Domains/Services/NetworkService/NetworkStack.swift) accepts Ethernet
broadcasts and frames for its own station. UDP Echo on port 7 requires a local
unicast destination and a nonzero source port. A single reusable output buffer
holds one packet. The input span ends before a send can suspend. The interface
tracks 32 neighbors, holds four packets, and allows three ARP attempts one
second apart. No sockets, TCP, DHCP, DNS or IPv4 fragment reassembly are provided.

The [independent peer](../../Tests/Network/ipv4.py) sends UDP before any ARP to
prove that each life starts cold. It answers the resulting query, requests the
guest's address, sends a bad UDP checksum, then checks an odd-length ping and
a 1472-byte UDP echo. [IPv4Demonstration](../../Tests/Guest/Boot/Network/IPv4Demonstration.swift)
advances the clock by 60 seconds. A new UDP echo must wait for resolution.
The peer ignores the first request and answers the retry one virtual second
later. It checks the held reply and another ping. The boot thread stops the
driver and sends one more tick. The service must notice the closed link and
exit while the clock is still open. The boot thread repeats the exchange
with fresh grants. Each boot checks 18 outgoing frames byte for byte, including
padding, and requires the original resource balance after both lives.
