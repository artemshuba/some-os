# Ethernet and IPv4 on VirtIO MMIO

[Architecture](../ARCHITECTURE.md) · [Drivers](Drivers.md) · [Domains](Domains.md)

The direct network self-test starts one optional interface and a test peer. It checks
the Ethernet link and then connects the IPv4 service. The interactive EFI product starts the same
service and a [web site](#web-site) when the machine has a network card; no profile requires one.
Run `make test-net` to boot twice with different device orders and MAC addresses,
`make test-tcp` for TCP connections to the service, and `make test-site` for the site.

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
retained over reset belongs to the old delivery account until released. The driver
has one more slot than the standard limit. The kernel checks the limit directly
on the new domain before the next exchange.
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
answers ICMP Echo, receives and sends UDP, and carries TCP segments, whose checksum it
verifies and fills in. The caller supplies monotonic time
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

TCP segments are never held, since TCP repeats them itself and times their answers. Ask
`prepareRoute` first. If it is `resolving`, keep the segment unmade until `takeRouteChange`
says that a neighbor has answered or been given up. `doubtRoute` has a neighbor asked for again.
Questions for segments leave room in the table for those of held packets.

Run `make test-host FILTER=IPv4Tests` for controlled time and packet tests, including
the [Ethernet boundary](../../Tests/LibraryTests/IPv4/EthernetBoundaryTests.swift).

## TCP library

[ConnectionTable](../../Libraries/TCP/Table/ConnectionTable.swift) holds the TCP connections of one
address, without a clock or a link. It finds the connection of a segment, opens one for a SYN to a
listening port and answers what belongs to none with a reset. The [IPv4 service](#ipv4-service) uses it.

Each [Connection](../../Libraries/TCP/Connection/Connection.swift) goes through the states of RFC 9293
from the answer to a SYN to TIME-WAIT. Its
[SendStream](../../Libraries/TCP/Connection/SendStream.swift) keeps written bytes until the peer
acknowledges them, and sends them again when it does not. Its
[ReceiveStream](../../Libraries/TCP/Connection/ReceiveStream.swift) puts what comes in order, keeps it
until it is read and decides what the peer has to be told.

The layer below verifies the checksum, which covers the IP addresses, before it parses a
[SegmentHeader](../../Libraries/TCP/Segments/SegmentHeader.swift), and fills it in after a segment
leaves. Give the table every segment that has come, then take `nextSegment` until it returns nil and
schedule the next wake-up from `nextDeadline`. A segment that was taken counts as sent. So ask
`nextDestination` first, and `postponeNext` while the way there is unknown: the connection waits without
losing time until `resumePostponed`. A connection whose peer has answered waits until `accept` gives it to
an owner, who has it until `release`. `nextChange` names the accepted connections that need their owner.

- **Losses.** The wait for an answer follows RFC 6298: one second at least, doubled each time up to 60.
  Three duplicate acknowledgments repair a loss sooner (RFC 5681 and 6582). The first retry deadline
  at or after 100 seconds of silence ends the connection (123 seconds for an initial one-second
  timeout). Up to four ranges past a gap are kept, and each segment past it is answered, so that
  the peer sees the loss.
- **Congestion.** With a 1460-byte MSS a connection begins with three full segments under way
  and grows by slow start and congestion avoidance. There is no selective acknowledgment and no window scaling.
- **Closed windows.** A probe goes after the same growing waits. A peer that answers may keep its window
  closed for as long as it likes: silence is counted from a probe without an answer, not between probes.
- **Places.** A connection takes its buffers with its place, since a window once offered is not taken
  back. A SYN without a place is dropped. At most half of the places wait for an answer to the SYN by
  default, and one that gets none after five retries is free again. A released connection in TIME-WAIT
  gives its buffers back and leaves a record. The oldest record makes room for a new one.
  Expiry precedes lookup even when a receive batch runs before the timer. Only a repeat of the
  original FIN extends the wait. Releasing unread data sends a reset even if the data carried FIN.
- **Ports.** Each listening port has a limit of its own for the places its connections hold, accepted or
  not. So an owner that accepts nothing fills its own port, as long as the limits together fit the table.
  The places for half-open connections are shared by all ports. A port that stops listening resets what
  nobody has accepted, and the accepted connections go on.
- **Cost.** A keyed hash finds a connection and a heap the next deadline, so neither grows with the
  number of connections as a search would. Connections take turns to send, one segment each.
- **Initial numbers.** They follow a clock of 4 µs and SipHash-2-4 over both ends (RFC 6528). The
  16-byte key comes from outside and must be random.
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

## HTTP library

[RequestHeadParser](../../Libraries/HTTP/RequestHeadParser.swift) reads the head of one request a byte at
a time, as the bytes of a stream come, and keeps one line at most. It checks the head against
[RFC 9112](https://www.rfc-editor.org/rfc/rfc9112.html) before anything it asks for is done, and refuses
it with a status:

- 400 for a malformed request line or field line, a bare CR, a folded line, whitespace before a colon,
  a missing or repeated `Host` in HTTP/1.1, and `Content-Length` together with `Transfer-Encoding`.
  The last could let a peer smuggle a second request past a proxy that frames the content differently.
- 413 for content, 501 for a transfer coding, 505 for a major version other than 1.
- 414 for a request line and 431 for a head longer than its
  [RequestLimits](../../Libraries/HTTP/RequestLimits.swift), 2 KiB and 8 KiB by default.

A complete [RequestHead](../../Libraries/HTTP/RequestHead.swift) gives the method, the path without its
query, and the version. An absolute-form target is reduced to its path, as a server must accept it.
[ResponseHead](../../Libraries/HTTP/ResponseHead.swift) writes the status line, the type and the length
of the content in bytes, `Allow` for 405 and `Connection: close`: a server of this library answers one
request per connection. Run `make test-host FILTER=HTTPTests` for the tests.

## Site format

[SiteFormat](../../Protocols/SiteFormat/) describes a site that is published into the object store as one
revision. The [publisher](#publishing) writes such a revision, and the [web server](#the-published-site) reads it.
It is a protocol and no library because its manifest is a value of the store's format, and a library imports nothing.

- A [SiteManifest](../../Protocols/SiteFormat/SiteManifest.swift) lists every file of a revision: its path,
  media type, length and SHA-256. The bytes of a file are in an entry named after its digest, so files
  with equal bytes share one, and an unchanged file is not written again. On opening a manifest the
  reader checks both generations against their size limits, the index, path uniqueness and versioned
  names. Only versioned entries may follow the current publication as carried files.
- A page takes several requests, and an update may come between them. So every file but the pages is
  published at a path that names its version, `/v/<16 digits of its SHA-256>/<name>`, and the pages refer to
  it there. A manifest carries the versioned files of the publication before it, and of no earlier one. A
  page from before two updates may find a file missing, but never gets another version of it.
- [PublishedList](../../Protocols/SiteFormat/PublishedList.swift) refuses a site before any of its bytes
  are taken: without `/index.html`, with a path no request can name, a path given twice, a version that is
  not the file's, or a media type with a control character, which could add a field to a response. It has at
  most 170 files, whose list takes less than half of a manifest, so the carried ones always fit. A site that
  replaces every file of the one before removes as many entries as it adds, and both stay within the 512
  names that one commit may change.

[PublicationParser](../../Protocols/SiteFormat/PublicationParser.swift) reads what the host sends in runs of
any length: a head with a magic that no HTTP request starts with, the list, then the files' bytes. It hashes
each file as it comes and leaves the bytes with its caller, so a file may be as large as the store has room
for. A publication may be committed only once the parser says that it ended whole.

[Tools/site-format.py](../../Tools/site-format.py) writes the same bytes on the host, and
`published()` in [Tools/site-content.py](../../Tools/site-content.py) gives the files of [Site/](../../Site/)
their versioned paths. One [fixture](../../Tests/LibraryTests/SiteFormat/Fixtures/publication.txt) pins the
format for both sides: `make test-host FILTER=SiteFormatTests` and `make test-site-format`.

## IPv4 service

[NetworkService](../../Domains/Services/NetworkService/NetworkService.swift) owns the addresses of one
link: ARP, ICMP Echo, UDP Echo, and TCP streams for servers in other domains when its grant has
[TransportSettings](../../Domains/Services/NetworkService/TransportSettings.swift). The settings reject
a TCP payload limit above 1460 bytes so that both headers and the payload fit the 1500-byte MTU.
Only the driver has the device capability. Of the normal boots, only the interactive EFI product starts a
network service, and only when the machine has a network card.

One task changes the interface and the connections. Relay tasks pass the driver's frames, its
receipts, the owner's questions and listeners, and what servers ask of their streams into one
[event](../../Domains/Services/NetworkService/NetworkEvent.swift) channel. The main task sends what there is to send, then waits for an event until the nearest deadline
of a request or a connection, on the [clock](Domains.md) of its grant. An idle service does not wake.
It takes up to eight events before it sends again, so that one acknowledgment answers a burst.

- **Sending.** Four frames may be with the driver, each in a page of the service's own allowance, and a
  receipt gives a place back. Segments take three of them at most, so that a busy stream cannot hold up
  an ARP reply. The service never waits for room. An answer without a place is dropped and counted.
- **Receiving.** Eight frames may wait for the service, as many as the driver has buffers posted. With four,
  a full window and the acknowledgments that came with it overran them, and one frame in nine was lost in
  a stream of one connection. The driver drops what comes beyond, and the counts tell how much.
  The driver's eight receive tasks do not keep the order of a burst: about one frame in ten came after a
  later one. TCP puts the stream in order, at the cost of extra acknowledgments.
- **Unknown neighbors.** A segment is made only once its next hop is known. Until then its connection
  waits and none of its timers run, while the others go on. A neighbor that did not answer three
  requests is asked again after a second, and segments to it count as lost until then. After three waits
  without an answer from the peer its next hop is asked for anew (RFC 1122, 4.2.3.5).
- **Keys.** The 16-byte secret behind the initial numbers comes from the entropy device and is new in each
  life. [Entropy](../../Domains/Drivers/Entropy/Entropy.swift) sends one
  [seed](../../Domains/Drivers/Entropy/EntropySeed.swift) and clears the page it came in.
- **Streams.** Servers reach their connections through [streams](#streams-to-servers). A datagram
  from port 7 gets no answer, since two echo services would answer each other for ever.
- **End.** A closed link ends the service, and with it every connection. The next life knows none of them
  and answers their segments with a reset.
- **Counts.** The owner asks on a channel and gets one
  [NetworkProgress](../../Domains/Services/NetworkService/NetworkProgress.swift) for each question.

[NetworkStack](../../Domains/Services/NetworkService/NetworkStack.swift) accepts Ethernet broadcasts and
frames for its own station. The interface tracks 32 neighbors and holds four UDP or ICMP packets. No
active opens, DHCP, DNS or IPv4 fragment reassembly are provided.

### Streams to servers

A server in another domain listens through the [Transport](../../Protocols/Transport/) protocol. The owner
of the service makes a channel of offers, sends the server a
[StreamListener](../../Protocols/Transport/StreamListener.swift) on it and the service a
[ListenerGrant](../../Protocols/Transport/ListenerGrant.swift) with the port and its connection limit.
The service clamps the limit to its table. Both are new in each life, so no stream outlives its service:
when the service ends, the server's next `accept` fails, and it waits for the next listener.

- **Offers.** The server pays for its streams. A waiting `accept` makes two channels and offers their ends
  to the service: requests with room for one per lane and replies with room for four. The service binds
  an offer to the next accepted connection and answers with the peer's address. The offer stands across
  a cancelled or timed-out `accept`.
- **Pages.** A [ByteStream](../../Protocols/Transport/ByteStream.swift) reads by sending an empty page
  of its own and getting it back filled, and writes by lending a full one. The service holds at most one
  page per lane and gives every page back. A read waits until the write before it has gone, so a peer that
  does not read stops its own stream and no other.
- **Interruption.** Cancellation and a deadline end only the wait. The answer stays on its lane, and
  the next operation there takes it first. A write waits for the one before it. If that wait is
  interrupted, the stream keeps the new bytes, `hasUnsentBytes` says so, and `flush()` sends them. No
  write may come before, since the stream holds one page of them at most.
- **End.** `finish()` sends a FIN once every byte is out. After cancellation a retry collects the
  pending answer without sending another finish request. Once the service has replied to both the
  final read and the finish, it releases the stream even if the server still holds its handle.
  TCP retains the connection until it is done. A stream dropped without a finish, a reply that finds
  the server's channel full, or a request out of turn resets that connection alone. A server that fails
  drops its streams, so its peers get a reset, never an end that looks whole.
- **Restarts.** A grant for a port that has a listener replaces it, so a server that starts again gets a
  new listener in the same life of the service. The old listener's end may come after the new grant,
  and closes nothing of the new one.

[StreamEcho](../../Tests/Guest/Domains/StreamEcho/StreamEcho.swift) is the echo service (RFC 862) on
these streams. It runs in a typed domain of its own and serves one stream per task, with a page each.

### Checks over a set clock

`make test-net` runs the service after the Ethernet tests, on a
[clock](../../Tests/Guest/Boot/Network/IPv4Demonstration.swift) the boot thread sets, with
10.0.2.15/24 and gateway 10.0.2.2. [IPv4Life](../../System/Network/IPv4Life.swift) wires a
fresh driver to it. The [independent peer](../../Tests/Network/ipv4.py) sends UDP before any ARP to
prove that each life starts cold. It answers the resulting query, requests the guest's address, sends
a bad UDP checksum, then checks an odd-length ping and a 1472-byte UDP echo. The boot thread advances
the clock by 60 seconds. A new UDP echo must wait for resolution. The peer ignores the first request
and answers the retry one virtual second later, which only a deadline can prompt. It checks the held
reply and another ping. The driver then stops, and the service must end by itself. The boot thread
repeats the exchange with fresh grants. Each boot checks 18 outgoing frames byte for byte, including
padding, and requires the original resource balance after both lives.

### Checks of TCP

`make test-tcp` boots the same kernel twice, on the hardware clock, each time with another peer. The
[scripted peer](../../Tests/Network/tcp.py) shares no code with the guest's TCP and verifies every
packet. In the first life it checks that:

- the answer to a cold SYN waits for ARP and goes at once when the address is known;
- 60,000 bytes come back whole, though the peer reorders and repeats segments and ignores two of the
  guest's;
- an unanswered segment comes again after a second and no sooner;
- a closed window is probed, bounds what the guest takes, and loses nothing once it opens;
- a closed port refuses, and a SYN without a place is dropped while the connections there go on;
- with the table full and no progress queries, the first SYN after a timeout takes the freed place;
- the stream ends in order after the peer's FIN.

The answers come from servers in domains of their own, which
[StreamServers](../../Tests/Guest/Boot/Network/StreamServers.swift) starts once and hands a new listener
in each life: StreamEcho on port 7, and on port 2007
[StreamProbe](../../Tests/Guest/Domains/StreamProbe/StreamProbe.swift), which does what the first four
bytes of a stream ask and writes what it saw in notes for the boot thread. With them the peer checks that:

- retaining finished streams up to the port limit still lets the next client connect;
- cancelling a finish while a controlled service holds its reply lets the next caller take that reply;
- a read that ran out of time leaves the bytes that came later to the next read, whole and in order;
- writes to a closed window that run out of time, after their bytes went and before, lose none of them and
  send none twice;
- a port whose server never accepts takes connections up to its own limit only, and other ports go on;
- a server that breaks the rules has that connection reset, and nothing else;
- a server that fails in the middle of a stream has it reset, not ended, and its next life listens
  on the same port in the same life of the service;
- an accept, a read and a write that wait when the driver faults all end, and a stream of the old life
  gets nothing more.

The boot thread then has the driver fault on its next transmission with connections open. The second
life gets a new key, asks for the peer twice before it is answered, resets the old connection and
carries a new one. After a planned stop the servers must end by themselves with all their pages back,
and all pages, slots, stacks and waits must be back. The guest also checks that the settings reject a
configured TCP payload limit of 1461 bytes. The peer ends each life with a UDP datagram, which the boot
thread sees in the service's counts. The probe's stream to a closed window enters TIME-WAIT, but only
the host tests see it end, and the expiry of a neighbor during a stream.

In the second boot the clients are [ordinary sockets of the host](../../Tests/Network/host-client.py).
QEMU's user network forwards one loopback port to port 7 of the guest and another to the probe's port,
and with `restrict=on` nothing else passes. QEMU accepts the host's connection itself and opens another
one to the guest, so the guest's peer is the TCP of libslirp. A successful `connect` proves nothing. The
verdict rests on the bytes that come back and on the end of the stream:

- a client writes and reads 1 MiB at the same time, closes its writing side and gets every byte and the end;
- a client that does not read stops its own stream. Another one exchanges 1 MiB meanwhile with the same
  server and a third with the probe, and the first loses nothing once it reads;
- four connections opened at once each get their own stream back;
- a connection that is open when the driver faults ends in the next life, and a new one works.

This boot does not see the segments, so it cannot tell a retransmission from a slow answer. Nor does it
measure speed: both ends and the emulated machine share the host's processors.

## Web site

When the machine has a network card, the interactive EFI product serves a small site on TCP port 8080
beside the shell. `make run-uefi` and `make run-keyboard` give QEMU a card on its user network, with
`restrict=on`, which reaches nothing outside, and forward port 8080 of the host's loopback interface to
the guest: the site is at <http://127.0.0.1:8080/>. `SITE_PORT=` picks another port of the host, and
`NETWORK=off` boots without a card, as before.

[NetworkStartup](../../System/Network/NetworkStartup.swift) starts it on the boot thread after the display.
It takes the network card and the entropy device, whose [seed](../../System/Network/ServiceSeeds.swift)
becomes the machine's key, and prints `network online` or `network unavailable`; without a card it prints
nothing. A supervisor runs each of the rest:

- The **network driver** gets a new [service](../../System/Network/NetworkLives.swift) in each life, at
  10.0.2.15/24 with gateway 10.0.2.2, on the hardware clock. Each life's TCP secret is SipHash of the
  life's number under the machine's key, so no two lives share one.
- The **web server**, [StaticSite](../../Domains/Services/StaticSite/StaticSite.swift), runs in a domain
  of its own. [SiteLives](../../System/Network/SiteLives.swift) hands each of its lives a new listener on
  port 8080 in the service under way, a clock and an account of four pages per connection, and of 16 more
  with a store. The number of connections also sets how many [slots](Domains.md#communication) the server
  may be charged for (`StaticSite.slotLimit`): 74 for eight. A connection's place is free as soon as its client
  has gone, while the task that served it may still wait for the store, so the server counts its tasks itself and
  accepts no ninth. A server that
  starts again listens in the same life of the service; a service that starts again takes the server's
  listener with it.
- The **publisher** runs beside it when the data disk may hold a store: see [Publishing](#publishing). What
  the two servers' lives have in common is in
  [StreamServerLives](../../System/Network/StreamServerLives.swift).

The server reads each request's head with the [HTTP library](#http-library), in a task of its own, and
waits 10 seconds for it: a client that sends less gets `408 Request Timeout`. It answers `GET` and `HEAD`
for the site's files, `404` for any other path, `405` for other methods and the library's status for a
refused head. A HEAD response omits the body even on errors and timeouts, preserving the length of
the corresponding GET. Each response closes the connection, so the server never reads a
second request on one. It then reads what the client still sends for two seconds, or 64 KiB, before it
lets the stream go, so that the client sees the whole response and not a reset.

A client that does not take a page of the response within 10 seconds loses its connection. One that takes a
little now and then would pass that for as long as it likes, so the whole response has a deadline as well
([StreamPace](../../Protocols/Transport/StreamPace.swift)): 30 seconds, and one for each 4 KiB of the file.

The built-in site is part of the server's code. [Tools/site-content.py](../../Tools/site-content.py) compiles the
files of [Site/](../../Site/) into a Swift function the server's domain builds with, and draws the Swift
bird of the boot panel as a PNG. A domain cannot hold an array literal in a global constant, so each file
is the body of a function. A page refers to another file as `{{/site.css}}`, which becomes the path that
file is served at.

### The published site

With a [data disk](Storage.md#the-data-disk-of-the-interactive-system) whose store holds the collection
`site`, the server serves its newest revision instead: a [manifest](#site-format) and one large value for each
file. It can only read it, through the storage domain, and has no right to the disk.

- **One revision for one response.** Each request asks the store for the number of the newest revision,
  which opens no session. The [RevisionShelf](../../Domains/Services/StaticSite/RevisionShelf.swift) opens a
  revision once, and every response from it shares its snapshot. The one before stays while responses use it,
  for at most 30 seconds, so the server takes two of the storage domain's four sessions at most. While both
  are taken, a still newer revision waits and requests get the one in place.
- **Pieces.** A file is read in runs of 65,424 bytes and written a page at a time, so its size does not decide
  how much memory a response takes. GET and HEAD compare the entry length in the same snapshot with
  the manifest before sending a response. GET reads the first run before the head. A file that cannot be read
  therefore gets `503 Service Unavailable`. When a later run cannot be read, the connection is reset: the
  client knows from `Content-Length` that the file is not whole.
- **Caches.** A path under `/v/` names the digest of its bytes, and its response says
  `Cache-Control: public, max-age=31536000, immutable`. Every other published file says `no-cache`.
- **What stands in.** The built-in site is served when there is no store or nothing was published in it. A
  store that broke, that is starting again or whose manifest cannot be read gives 503. The built-in site never
  takes its place, since that would hide the loss.

A fault of the storage domain ends every session, and the responses under way. The next life sends the server
a new right, the shelf drops what it opened from the last one, and requests open the revision again.

### Publishing

`make run-site` boots the system with a data disk of its own, `build/site-disk.img`, which it makes when there is
none. From another terminal `make publish-site` then sends the files of [Site/](../../Site/), which clients get
from the next request on; `make rollback-site` goes back to the revision before, or to `REVISION=<number>`; and
`make site-state` says where the site is. Nothing restarts, and the disk keeps the revisions. The same disk holds the
[installed programs](Storage.md#installing-programs), which `run-site` puts there first.

[SitePublisher](../../Domains/Services/SitePublisher/SitePublisher.swift) takes them on port 8081, in a domain of
its own. It has a right to the collection `site` that writes. The web server's right does not, and neither
domain reaches the disk. Without a data disk there is no publisher, and `run-uefi` forwards no port to one.

- **Whoever reaches the port may publish.** There is no key and no encryption. The host forwards the port from
  its loopback interface alone, so this is any user of the host.
- **One request, one line.** The client sends a [publication](#site-format), a rollback or a question for the
  state, and ends its side. The [answer](../../Domains/Services/SitePublisher/PublisherAnswer.swift) is
  `published 7`, `current 7 <SHA-256 of the list>`, `current 7 unreadable`, `refused: ` with the reason, or
  `unknown 6`. A refusal
  comes as soon as it is known, and the publisher then reads what is still sent, for ten seconds at most, so that
  the client sees the answer and not a reset.
- **All or nothing.** [SiteUpdate](../../Domains/Services/SitePublisher/SiteUpdate.swift) writes the files into
  one transaction as they come and commits it once the parser says that the publication ended whole. Until then
  no client sees any of it, and a transfer that breaks leaves nothing. A file whose digest the revision before
  already has is not written again.
- **No update is lost.** The [tool](../../Tools/publish-site.py) names the revision its change was made for, and
  the publisher refuses it when the site is at another.
- **A broken site is no base.** The publisher asks the store for the length of every file that a manifest lists.
  When one is missing or has another length, the web server would give 503. The state is then `unreadable`, a
  rollback to that revision is refused, and a publication starts from an empty collection. So the tool sends files
  that the manifest already names, and that repairs the site. The bytes themselves are not read: a file that
  the disk damaged without a change of its length passes, and publishing it again does not write it anew.
- **Going back goes forward.** A rollback commits the earlier content as the next revision, so history only
  grows. A revision that the store has reclaimed cannot be reached any more, and one without a manifest is
  refused.
- **One client at a time.** A second one is told that the publisher is busy. So the publisher takes one session of
  the storage domain at most. A client that is silent for 10 seconds, or slower than a page a second after the
  first 30, loses its place. The time that the store takes is not counted as the client's.
- **Room.** When the store has to reclaim an old revision first, the publisher waits with its transaction open, and
  then repeats the step that was refused, be it a run of a file or the commit
  (`Transaction.commit(waitingForRoomIn:)`). The client notices only that its bytes are taken later. The store
  protects the newest revision and the one before it while the next is written. So a site of which every byte
  changes may take up to a third of the store's room, and one that does not fit is refused with `no space`.
- **A lost answer.** A storage domain that ends in the middle of a commit leaves the outcome open, and the answer
  is `unknown`. The tool then asks for the state, as it does when the connection breaks. At the revision before,
  nothing was published. A publication is known to be there by the digest of its list. A rollback has none that the
  tool knows, and the new revision may be somebody else's: the tool then fails, says where the site is and leaves
  the next step to its user.

### Shutdown of the network

`shutdown` stops the network after the shell: the driver stops, the service ends with it, the servers'
listeners end and the servers finish their connections. The service and both servers share a clock.
The kernel checks each domain's pages when it ends and checks for outstanding waits on that clock
once the last server has ended. After releasing the supervisors and the network
port, the kernel checks buffer pages, slots and thread stacks against their counts before the interactive
services started. It reports the result together with the service and server checks and the life counts, the publisher's
among them when there was one.

### Checks of the site

`make test-site` boots a test build of the product, whose server also takes `/test/fault-site`, which
faults the server, and `/test/fault-link`, which has the kernel arm a fault of the driver at its next
transmission and waits until it is armed. Either breaks before the response, so the client knows that
the next request goes to the new life. Its [host client](../../Tests/UEFI/site.py) talks to the forwarded
port and checks that:

- each file comes whole, with its type and length, and HEAD omits content on success and refusal;
- a request split anywhere, one byte at a time included, gets the same answer;
- each refused request gets its status: 400, 404, 405, 413, 414, 431, 501 and 505;
- a silent client and an incomplete HEAD each get 408 while eight other requests complete;
- neither request that breaks something gets a response, and after each the site answers again and the
  shell still does;
- `shutdown` reports two lives of each and all pages back, and the port then refuses connections.
  The test server waits on the shared clock for 250 ms as it exits so that a check made as soon as
  the network service ends can still see the server's wait.

The other EFI tests boot without a network card, and check that the product behaves as before.

`make test-site-publication` serves the site from the store of a data disk. A host test writes the store with
the store's own library: two revisions, from publications that `Tools/site-format.py` made. The
[test](../../Tests/UEFI/site-publication.py) checks that:

- every file comes with its bytes, type and caching, one of 3 MiB and an empty one included, and a versioned
  file of the revision before is still there;
- the store refuses each change that the server asks for, through its interface and past it;
- a fault of the storage domain in the middle of a large file cuts responses short and never changes their
  bytes, and the site then answers again;
- all eight connections read that file at once, before and after a fault of the server;
- twelve clients that leave in the middle hold nothing;
- the site comes back after a fault of the server or the driver, and after a restart with the same disk;
- an unusable store, a missing manifest, a missing index or an incorrect file length gives 503, and an empty
  store the built-in site;
- `shutdown` gets all pages back, and the disk's bytes never change.

It catches [a server that hides a lost store](../../Tests/Breakages/site-hides-a-lost-store.txt),
[one that may write](../../Tests/Breakages/site-may-write.txt),
[one that trusts the listed length of a file](../../Tests/Breakages/site-trusts-the-listed-length.txt),
[one whose next life gets a right that is over](../../Tests/Breakages/site-loses-its-store-with-a-fault.txt)
and [one whose next life gets fewer slots](../../Tests/Breakages/next-life-gets-the-standard-slot-limit.txt).

`make test-site-publisher` publishes to the kernel that ships, over the network and with the tool's own
functions, starting from an empty store of 64 MiB. The [test](../../Tests/UEFI/site-publisher.py) checks that:

- the first site takes the built-in one's place without a restart, and the same site again is no new revision;
- requests that are cut, damaged, too long, stale, no publication at all or against the format's rules change
  nothing, and each gets its reason;
- a second client is told that the publisher is busy, and a client that leaves in the middle, with or without a
  reset, makes way at once;
- six clients that read a file of 1 MiB through three updates each get one version of it whole, and never an
  older one than before;
- the files a page refers to are still there after the next update;
- a rollback gives back the site before, a given one and the first;
- three sites in a row of 170 files with the longest list the format allows are published and served;
- the revision, its bytes and its history are there after a restart, and the host's own reader accepts the disk;
- the tool's commands publish, go back and tell the state, and the launcher forwards both ports;
- a site whose manifest gives its index a wrong length is no target of a rollback, and publishing the same files
  again repairs it;
- a store of 3 MiB, which three sites of 500 KB fill, takes ten in a row, each in the place of an old one, and
  refuses one that is larger than itself;
- `shutdown` gets all pages back.

It catches [a publisher that commits a cut transfer](../../Tests/Breakages/publisher-commits-a-cut-transfer.txt),
[one that ignores the expected revision](../../Tests/Breakages/publisher-ignores-the-expected-revision.txt),
[one that forgets the page before](../../Tests/Breakages/publisher-forgets-the-page-before.txt),
[one that a lost client keeps busy](../../Tests/Breakages/publisher-stays-taken-by-a-lost-client.txt),
[one that trusts the listed lengths](../../Tests/Breakages/publisher-trusts-the-listed-lengths.txt),
[one that goes back to a broken site](../../Tests/Breakages/publisher-goes-back-to-a-broken-site.txt) and a server
[whose responses go on from the newest revision](../../Tests/Breakages/site-reads-from-the-newest-revision.txt).
It also prints how long a page takes, and how fast a file is read and published. These are for the reader, not
limits: guest, QEMU and client share the host's processors.

`make test-site-faults` breaks what a publication depends on, with the test build and one disk in three boots. The
storage domain's first life faults while files are read, and each of the next three in its first commit: before the
superblock, with it on its way to the disk, and after the commit but before its answer. The publisher faults before
or after its commit when a publication has a file with the path that asks for it. The
[test](../../Tests/UEFI/site-faults.py) checks that:

- after each of these the site is the one before or the new one, whole, and the tool says which;
- a driver fault in the middle of a transfer publishes nothing;
- the publisher waits for space and retries the second write of `/test/wait-for-room` without losing the first.
  The test build injects one reclamation ticket before that write. The storage domain handles the wait and
  the host checks the entire file. On the small disk alone, background cleanup can finish before a write needs room;
- a reader too slow for its revision gives it up after 30 seconds, and the update that waited for that is served
  then, while all other clients get the revision in place;
- a reader too slow for its response loses its connection, with a part of the right bytes and no other;
- a publisher's client that is silent, or sends a byte now and then, is told that it is too slow;
- 24 clients that leave, eight at a time, hold nothing: eight others are served at once, and updates are seen;
- after a restart the site is at the same revision, and so it is when QEMU is killed in the middle of a
  publication; the next one succeeds;
- each clean `shutdown` reports the lives there must have been, with all pages back.

To see the end of a response without waiting for minutes, the test build gives published files under `/test/` only
10 seconds. The test catches [a server that keeps a retired
revision](../../Tests/Breakages/site-keeps-a-retired-revision.txt),
[one that lets a slow client stay](../../Tests/Breakages/site-lets-a-slow-client-stay.txt),
[one with more sessions than places](../../Tests/Breakages/site-serves-more-sessions-than-places.txt) and
[a publisher that hides an unknown commit](../../Tests/Breakages/publisher-hides-an-unknown-commit.txt).
It also catches [a publisher that does not wait for room](../../Tests/Breakages/publisher-forgets-to-make-room.txt).
QEMU's disk is a file, so killing QEMU loses no write that the host has taken: this shows a store cut off in
the middle of a transaction, and not a disk that loses its cache. The
[store's own tests](Storage.md#verification) cover that on a simulated disk.

`make test-site-publication` cannot show a response that keeps one run while it reads the next: whether the pages then run out depends on
how many responses read at the same moment.
