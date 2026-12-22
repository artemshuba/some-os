import Ethernet
import IPv4
import NetworkLink
import TCP
import Transport
import someOS

/// The link, the interface and the connections of the service, without its channels and tasks. Reads of
/// a message end before anything is sent.
struct NetworkStack: ~Copyable {
    /// Frames accepted, discarded or sent since the readiness report.
    var progress = NetworkProgress()

    /// The port of the UDP echo service (RFC 862).
    private static let echoPort: UInt16 = 7

    private var interface: IPv4Interface

    /// The TCP connections and their streams, or nil when the service has no secret for them.
    private var streams: Streams?

    /// The packet to send next.
    private var output = Array(repeating: UInt8(0), count: IPv4Interface.maximumTransmissionUnit)

    /// The segment on its way into that packet.
    private var segment: [UInt8]

    /// Rejects a mismatched link or invalid static configuration before the first tick. The relays of
    /// listeners and streams send their events to `sink`.
    init?(link: LinkReport, grant: borrowing ServiceGrant, sink: EventSink) {
        guard link.accepted, link.maximumBytes == EthernetFrame.maximumBytes,
            let mac = HardwareAddress(rawValue: link.address),
            let configuration = InterfaceConfiguration(
                hardwareAddress: mac, address: grant.address, prefixLength: grant.prefixLength, gateway: grant.gateway),
            let limits = InterfaceLimits()
        else { return nil }

        interface = IPv4Interface(configuration: configuration, limits: limits)
        segment = []

        if let transport = grant.transport {
            let table = ConnectionTable(
                localAddress: configuration.address.rawValue, secret: transport.secret, limits: transport.limits)
            streams = Streams(table: table, sink: sink)
            segment = Array(repeating: 0, count: transport.limits.connection.outputByteCount)
        }
    }

    /// Consumes the message page and leaves an immediate reply, if any, in the output buffer.
    mutating func receive(_ frame: consuming LinkFrame, now: MonotonicInstant) -> Transmission? {
        progress.received &+= 1
        let range = frame.first
        return frame.second.withBytes { bytes in
            guard EthernetFrame.fits(offset: range.offset, length: range.length, capacity: bytes.count) else {
                return drop()
            }

            let data = bytes.extracting(range.offset..<(range.offset + range.length))
            let local = interface.configuration.hardwareAddress
            guard let header = EthernetFrame.header(data),
                header.destination == local.rawValue || header.destination == HardwareAddress.broadcast.rawValue,
                let source = HardwareAddress(rawValue: header.source), source.isStation, source != local,
                let kind = LinkProtocol(rawValue: header.type)
            else { return drop() }

            let packet = data.extracting(EthernetFrame.headerBytes..<data.count)
            return receive(packet, as: kind, broadcast: header.destination != local.rawValue, now: now)
        }
    }

    /// When ``next(_:takesSegments:)`` has something to do even if nothing else happens, or nil when it
    /// has not. Holds once that call has returned nil.
    func deadline(takesSegments: Bool) -> ClockInstant? {
        let resolution = interface.nextDeadline?.nanoseconds
        let transport = takesSegments ? streams?.table.nextDeadline?.nanoseconds : nil

        guard let resolution, let transport else {
            return (resolution ?? transport).map { ClockInstant(nanoseconds: $0) }
        }

        return ClockInstant(nanoseconds: min(resolution, transport))
    }

    /// Has the streams whose connections something has happened to take it, and the servers that wait
    /// accept the connections that wait.
    mutating func serveStreams() {
        streams?.serveChanges()
    }

    /// Takes an event of a listener or a stream. Without connections the service has no streams, and
    /// what came with the event goes back.
    mutating func serve(_ event: consuming NetworkEvent) {
        var event = event

        switch event.first {
        case .listener:
            if let grant = event.second.second.second.take() {
                streams?.register(grant)
            }

        case .offer(let serial):
            if let offer = event.second.second.first.take() {
                streams?.take(offer, from: serial)
            }

        case .listenerClosed(let serial):
            streams?.closeListener(serial)

        case .request(let tag, let kind):
            streams?.receive(kind, page: event.second.first.take(), for: tag)

        case .streamClosed(let tag):
            streams?.closeStream(tag)

        case .frame, .receipt, .question, .closed:
            break
        }
    }

    /// Waits for the relays that streams and listeners no longer need.
    mutating func awaitRetiredRelays() async {
        await streams?.awaitRetired()
    }

    /// Ends every stream and listener, and waits for their relays.
    mutating func endStreams() async {
        await streams?.end()
    }

    /// Replaces the output with the next ready packet, if any. A TCP segment is among them only if the
    /// caller `takesSegments` now.
    ///
    /// A segment is made only once its next hop is known, and until then its connection waits without
    /// losing time. When nobody answers for the next hop, the segment is made and lost, as on any bad
    /// way: the connection tries again later, and gives up in the end.
    mutating func next(_ now: MonotonicInstant, takesSegments: Bool) -> Transmission? {
        var packet = output.mutableSpan

        if let transmission = interface.nextTransmission(into: &packet, now: now) {
            return transmission
        }

        guard takesSegments else { return nil }

        if interface.takeRouteChange() {
            streams?.table.resumePostponed()
        }

        var buffer = segment.mutableSpan
        let moment = TransportInstant(nanoseconds: now.nanoseconds)

        while let rawAddress = streams?.nextDestination(now: moment) {
            let address = IPv4Address(rawValue: rawAddress)

            if interface.prepareRoute(to: address, now: now) == .resolving {
                streams?.table.postponeNext()
                continue
            }

            guard let outgoing = streams?.table.nextSegment(into: &buffer, now: moment) else { break }
            let bytes = buffer.span.extracting(0..<outgoing.byteCount)
            let transmission = interface.sendSegment(bytes, to: address, into: &packet, now: now)

            if outgoing.doubtsRoute {
                interface.doubtRoute(to: address, now: now)
            }

            if let transmission {
                return transmission
            }
        }

        // The connections that wait may have left a question for the link.
        return interface.nextTransmission(into: &packet, now: now)
    }

    /// Copies exactly the pending packet into a fresh transferable message.
    func frame(for transmission: Transmission, using allowance: borrowing PageAllowance) -> LinkFrame? {
        guard var page = try? allowance.take(pages: 1) else { return nil }
        page.withMutableBytes { bytes in
            EthernetFrame.writeHeader(
                to: &bytes, destination: transmission.destination.rawValue,
                source: interface.configuration.hardwareAddress.rawValue, type: transmission.linkProtocol.rawValue)

            for index in 0..<transmission.byteCount {
                bytes[EthernetFrame.headerBytes + index] = output[index]
            }
        }

        // A fresh message page is zeroed, including all padding after the packet.
        let length = max(60, EthernetFrame.headerBytes + transmission.byteCount)
        return Pair(FrameRange(length: length), page)
    }

    private mutating func receive(
        _ packet: Span<UInt8>, as kind: LinkProtocol, broadcast: Bool, now: MonotonicInstant
    ) -> Transmission? {
        var buffer = output.mutableSpan

        switch interface.receive(packet, as: kind, groupAddressed: broadcast, into: &buffer, now: now) {
        case .consumed:
            return nil
        case .dropped:
            return drop()
        case .reply(let transmission):
            return transmission
        case .datagram(let datagram):
            // Two echo services would answer each other for ever.
            guard datagram.destination.address == interface.configuration.address,
                datagram.destination.port == Self.echoPort, datagram.source.port != 0,
                datagram.source.port != Self.echoPort
            else { return drop() }

            let payload = packet.extracting(datagram.payload)

            let outcome = interface.send(
                payload, from: datagram.destination.port, to: datagram.source, into: &buffer, now: now)

            switch outcome {
            case .transmit(let transmission):
                progress.echoedDatagrams &+= 1
                return transmission
            case .held:
                progress.echoedDatagrams &+= 1
                return nil
            case .refused:
                return drop()
            }
        case .segment(let segment):
            let bytes = packet.extracting(segment.bytes)

            guard streams != nil, let header = try? SegmentHeader(in: bytes) else { return drop() }

            streams?.table.receive(
                bytes.extracting(header.payload), under: header, from: segment.source.rawValue,
                now: TransportInstant(nanoseconds: now.nanoseconds))

            return nil
        }
    }

    private mutating func drop() -> Transmission? {
        progress.dropped &+= 1
        return nil
    }
}
