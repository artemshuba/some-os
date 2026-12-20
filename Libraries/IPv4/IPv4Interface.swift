/// One network interface of a host: it answers ARP requests and ICMP Echo Requests for its address,
/// takes and sends UDP datagrams, and carries TCP segments.
///
/// It reads and writes what Ethernet frames carry, and does nothing by itself: it has no clock, no
/// task and no link. After each call to ``receive(_:as:groupAddressed:into:now:)`` or
/// ``send(_:from:to:into:now:)``, and at ``nextDeadline``, its owner calls
/// ``nextTransmission(into:now:)`` until that returns nil.
///
/// A datagram waits here for its next hop's Ethernet address, the latest for each hop. A TCP segment
/// never does: a whole window of them would push each other out. So ask ``prepareRoute(to:now:)``
/// before making one, and again after ``takeRouteChange()``.
///
/// Whatever a packet says, its worst is to be dropped. The memory is taken when the interface is
/// made, and no packet makes it grow.
public struct IPv4Interface: ~Copyable {
    /// The most bytes of a packet: what an Ethernet frame carries (RFC 894). An output buffer holds
    /// as many.
    public static let maximumTransmissionUnit = 1500

    /// The most bytes of a TCP segment, including its header, in one outgoing packet.
    public static var maximumSegmentByteCount: Int {
        maximumTransmissionUnit - IPv4Header.byteCount
    }

    /// The most bytes of data in a datagram to send.
    public static var maximumDatagramByteCount: Int {
        maximumTransmissionUnit - IPv4Header.byteCount - UDPHeader.byteCount
    }

    /// The interface's addresses.
    public let configuration: InterfaceConfiguration

    /// How many held datagrams were lost because their neighbor never answered.
    public private(set) var unansweredDatagramCount: UInt64 = 0

    /// How many held datagrams were lost because a later one for the same neighbor took their place.
    public private(set) var replacedDatagramCount: UInt64 = 0

    /// The link's hosts.
    private var neighbors: NeighborTable

    /// Whether a neighbor has answered or been given up since ``takeRouteChange()``.
    private var routesChanged = false

    /// The packets whose next hop is asked for.
    private var held: HeldDatagrams

    /// When ``nextTransmission(into:now:)`` has something to do even if nothing else happens, or nil
    /// when it has not. Holds once that call has returned nil.
    public var nextDeadline: MonotonicInstant? {
        neighbors.nextDeadline
    }

    /// An interface with these addresses that knows no neighbor yet.
    public init(configuration: InterfaceConfiguration, limits: InterfaceLimits) {
        self.configuration = configuration
        neighbors = NeighborTable(limits: limits)
        held = HeldDatagrams(count: limits.heldDatagramCount, byteCount: Self.maximumTransmissionUnit)
    }

    // MARK: - Receiving

    /// Takes what an Ethernet frame carried, its padding included.
    ///
    /// `groupAddressed` says whether the frame's destination was a broadcast or a multicast address,
    /// ``HardwareAddress/isGroup``.
    /// The output buffer has changed only when the result is ``Reception/reply(_:)``, or when a reply
    /// was made and is held.
    ///
    /// - Precondition: `output` holds ``maximumTransmissionUnit`` bytes.
    public mutating func receive(
        _ packet: Span<UInt8>, as linkProtocol: LinkProtocol, groupAddressed: Bool,
        into output: inout MutableSpan<UInt8>, now: MonotonicInstant
    ) -> Reception {
        do throws(PacketError) {
            switch linkProtocol {
            case .arp:
                return receive(try ARPPacket(in: packet), into: &output, now: now)

            case .ipv4:
                let header = try IPv4Header(in: packet)

                if let reason = refusal(of: header, groupAddressed: groupAddressed) {
                    return .dropped(reason)
                }

                let message = packet.extracting(header.payload)

                switch header.transport {
                case IPv4Header.icmp:
                    return try receiveMessage(message, under: header, into: &output, now: now)
                case IPv4Header.udp:
                    return try receiveDatagram(message, under: header)
                case IPv4Header.tcp:
                    return try receiveSegment(message, under: header)
                default:
                    return .dropped(.unsupportedProtocol)
                }
            }
        } catch {
            return .dropped(.malformed(error))
        }
    }

    /// Learns the sender's Ethernet address, and answers a request for this interface's.
    private mutating func receive(
        _ packet: ARPPacket, into output: inout MutableSpan<UInt8>, now: MonotonicInstant
    ) -> Reception {
        guard packet.senderHardware != configuration.hardwareAddress else {
            return .dropped(.invalidSource)
        }

        guard packet.senderAddress != configuration.address else {
            return .dropped(.addressConflict)
        }

        let isRequestForThisHost = packet.operation == .request && packet.targetAddress == configuration.address
        var isLearned = false

        // A probe comes from no address, and an address outside the subnet is never a next hop.
        if configuration.subnet.containsHost(packet.senderAddress) {
            isLearned = neighbors.learn(
                packet.senderHardware, of: packet.senderAddress, addsNeighbor: isRequestForThisHost, now: now)
            routesChanged = routesChanged || isLearned
        }

        guard isRequestForThisHost else {
            let isForThisHost = packet.targetAddress == configuration.address
            return isLearned ? .consumed : .dropped(isForThisHost ? .unsolicitedReply : .notForThisHost)
        }

        let reply = ARPPacket(
            .reply, from: configuration.hardwareAddress, configuration.address,
            to: packet.senderHardware, packet.senderAddress)
        reply.store(into: &output)

        return .reply(
            Transmission(destination: packet.senderHardware, linkProtocol: .arp, byteCount: ARPPacket.byteCount))
    }

    /// Why the datagram under `header` is not for this host to read, or nil when it is.
    private func refusal(of header: IPv4Header, groupAddressed: Bool) -> DropReason? {
        guard configuration.isSender(header.source) else {
            return .invalidSource
        }

        if header.destination == configuration.address {
            guard !groupAddressed else {
                return .groupFrameForOneHost
            }
        } else if !configuration.isBroadcast(header.destination) {
            return .notForThisHost
        }

        guard !header.isFragment else {
            return .fragment
        }

        return header.payload.upperBound > Self.maximumTransmissionUnit ? .oversized : nil
    }

    /// Answers an Echo Request. One for many hosts stays unanswered, as their answers together would
    /// flood the sender (RFC 1122, 3.2.2.6).
    private mutating func receiveMessage(
        _ message: Span<UInt8>, under header: IPv4Header, into output: inout MutableSpan<UInt8>,
        now: MonotonicInstant
    ) throws(PacketError) -> Reception {
        guard try EchoRequest.isRequest(message), header.destination == configuration.address else {
            return .dropped(.unsupportedMessage)
        }

        guard let nextHop = configuration.nextHop(to: header.source) else {
            return .dropped(.noRoute)
        }

        guard canDispatch(to: nextHop, now: now) else {
            return .dropped(.noRoom)
        }

        let reply = IPv4Header(
            from: configuration.address, to: header.source, transport: IPv4Header.icmp,
            payloadByteCount: message.count)
        reply.store(into: &output)
        EchoRequest.storeReply(to: message, into: &output, at: reply.payload.lowerBound)

        guard let transmission = dispatch(reply, to: nextHop, from: output, now: now) else {
            return .consumed
        }

        return .reply(transmission)
    }

    /// Finds the data of a UDP datagram in the packet it came in.
    private func receiveDatagram(
        _ message: Span<UInt8>, under header: IPv4Header
    ) throws(PacketError) -> Reception {
        let datagram = try UDPHeader(in: message, from: header.source, to: header.destination)
        let start = header.payload.lowerBound

        return .datagram(
            ReceivedDatagram(
                source: UDPEndpoint(address: header.source, port: datagram.sourcePort),
                destination: UDPEndpoint(address: header.destination, port: datagram.destinationPort),
                payload: start + datagram.payload.lowerBound..<start + datagram.payload.upperBound))
    }

    /// Verifies a TCP segment. One whose answer has no way back is refused, as no connection could come
    /// of it.
    private func receiveSegment(_ segment: Span<UInt8>, under header: IPv4Header) throws(PacketError) -> Reception {
        guard header.destination == configuration.address else {
            return .dropped(.groupSegment)
        }

        guard segment.count >= SegmentChecksum.leastSegmentByteCount else {
            throw .truncated
        }

        guard SegmentChecksum.isRight(in: segment, from: header.source, to: header.destination) else {
            throw .badChecksum
        }

        guard configuration.nextHop(to: header.source) != nil else {
            return .dropped(.noRoute)
        }

        return .segment(ReceivedSegment(source: header.source, bytes: header.payload))
    }

    // MARK: - Sending

    /// Sends `payload` in a UDP datagram from `sourcePort` of this host to another host.
    ///
    /// - Precondition: `output` holds ``maximumTransmissionUnit`` bytes.
    public mutating func send(
        _ payload: Span<UInt8>, from sourcePort: UInt16, to destination: UDPEndpoint,
        into output: inout MutableSpan<UInt8>, now: MonotonicInstant
    ) -> SendOutcome {
        guard payload.count <= Self.maximumDatagramByteCount else {
            return .refused(.tooLong)
        }

        guard let nextHop = configuration.nextHop(to: destination.address) else {
            return .refused(.noRoute)
        }

        guard canDispatch(to: nextHop, now: now) else {
            return .refused(.noRoom)
        }

        let source = UDPEndpoint(address: configuration.address, port: sourcePort)
        let header = IPv4Header(
            from: source.address, to: destination.address, transport: IPv4Header.udp,
            payloadByteCount: UDPHeader.byteCount + payload.count)
        header.store(into: &output)
        UDPHeader.storeDatagram(
            payload, from: source, to: destination, into: &output, at: header.payload.lowerBound)

        guard let transmission = dispatch(header, to: nextHop, from: output, now: now) else {
            return .held
        }

        return .transmit(transmission)
    }

    /// Leaves the next packet the interface has to send in `output`, or returns nil when there is
    /// none now: a held datagram whose next hop answered, or a request for one that has not.
    ///
    /// - Precondition: `output` holds ``maximumTransmissionUnit`` bytes.
    public mutating func nextTransmission(
        into output: inout MutableSpan<UInt8>, now: MonotonicInstant
    ) -> Transmission? {
        for index in held.indices {
            guard let nextHop = held.nextHop(at: index) else {
                continue
            }

            guard let destination = neighbors.hardwareAddress(of: nextHop, now: now) else {
                // The answer may have come and been forgotten before this call.
                neighbors.resolve(nextHop, now: now)
                continue
            }

            let byteCount = held.release(at: index, into: &output)
            return Transmission(destination: destination, linkProtocol: .ipv4, byteCount: byteCount)
        }

        while let step = neighbors.nextStep(now: now) {
            switch step {
            case .request(let address):
                return storeRequest(for: address, into: &output)

            case .giveUp(let address):
                routesChanged = true

                if held.discard(for: address) {
                    unansweredDatagramCount += 1
                }
            }
        }

        return nil
    }

    // MARK: - Sending segments

    /// Whether a TCP segment to `destination` can go now. Starts asking for its next hop if that is not
    /// known: ``nextTransmission(into:now:)`` then has the request.
    public mutating func prepareRoute(to destination: IPv4Address, now: MonotonicInstant) -> RouteReadiness {
        guard let nextHop = configuration.nextHop(to: destination) else {
            return .unreachable
        }

        return neighbors.prepare(nextHop, now: now)
    }

    /// Whether a neighbor has answered or been given up since the last call, so that packets that waited
    /// for one may go, or are lost.
    public mutating func takeRouteChange() -> Bool {
        defer { routesChanged = false }
        return routesChanged
    }

    /// Has the next hop to `destination` be asked for again before anything else goes there: that host
    /// has not answered for a while, and the hop may have moved (RFC 9293, MUST-20).
    public mutating func doubtRoute(to destination: IPv4Address, now: MonotonicInstant) {
        if let nextHop = configuration.nextHop(to: destination) {
            neighbors.doubt(nextHop, now: now)
        }
    }

    /// Puts a TCP segment into a packet to another host, with its checksum. Returns nil, and the segment
    /// is lost, unless ``prepareRoute(to:now:)`` says ``RouteReadiness/ready`` at this moment.
    ///
    /// - Precondition: `segment` is a whole one whose checksum is zero, and fits in a packet. `output`
    ///   holds ``maximumTransmissionUnit`` bytes.
    public func sendSegment(
        _ segment: Span<UInt8>, to destination: IPv4Address, into output: inout MutableSpan<UInt8>,
        now: MonotonicInstant
    ) -> Transmission? {
        precondition(
            segment.count >= SegmentChecksum.leastSegmentByteCount
                && segment.count <= Self.maximumSegmentByteCount,
            "a packet carries one whole segment")

        guard let nextHop = configuration.nextHop(to: destination),
            let hardwareAddress = neighbors.hardwareAddress(of: nextHop, now: now)
        else {
            return nil
        }

        let header = IPv4Header(
            from: configuration.address, to: destination, transport: IPv4Header.tcp,
            payloadByteCount: segment.count)
        header.store(into: &output)
        output.copy(segment, to: header.payload.lowerBound)
        SegmentChecksum.store(into: &output, at: header.payload, from: header.source, to: destination)

        return Transmission(
            destination: hardwareAddress, linkProtocol: .ipv4, byteCount: header.payload.upperBound)
    }

    // MARK: - Dispatching

    /// Whether a packet to `nextHop` can go now or be held.
    private func canDispatch(to nextHop: IPv4Address, now: MonotonicInstant) -> Bool {
        neighbors.hardwareAddress(of: nextHop, now: now) != nil || held.hasRoom(for: nextHop)
    }

    /// Says where the packet in `output` goes, or holds a copy and returns nil when its next hop has
    /// to be asked for first.
    ///
    /// - Precondition: ``canDispatch(to:now:)`` says yes.
    private mutating func dispatch(
        _ header: IPv4Header, to nextHop: IPv4Address, from output: borrowing MutableSpan<UInt8>,
        now: MonotonicInstant
    ) -> Transmission? {
        let byteCount = header.payload.upperBound

        if let destination = neighbors.hardwareAddress(of: nextHop, now: now) {
            return Transmission(destination: destination, linkProtocol: .ipv4, byteCount: byteCount)
        }

        if held.hold(output.span.extracting(0..<byteCount), for: nextHop) {
            replacedDatagramCount += 1
        }

        neighbors.resolve(nextHop, now: now)

        return nil
    }

    /// Stores a request for the Ethernet address of the neighbor at `address`.
    private func storeRequest(for address: IPv4Address, into output: inout MutableSpan<UInt8>) -> Transmission {
        let request = ARPPacket(
            .request, from: configuration.hardwareAddress, configuration.address, to: .unknown, address)
        request.store(into: &output)

        return Transmission(destination: .broadcast, linkProtocol: .arp, byteCount: ARPPacket.byteCount)
    }
}
