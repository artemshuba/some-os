import IPv4
import Testing

/// An interface with its output buffer and a clock that moves only when a test says so.
final class InterfaceBench {
    /// A packet the interface had for the link.
    struct Sent: Equatable {
        let destination: [UInt8]
        let linkProtocol: LinkProtocol
        let packet: [UInt8]
    }

    /// What fills the output before each call, so that a byte left unwritten shows.
    private static let filler: UInt8 = 0xee

    private var interface: IPv4Interface
    private var output = [UInt8](repeating: 0, count: IPv4Interface.maximumTransmissionUnit)

    /// The time the interface is told.
    private(set) var now = MonotonicInstant(nanoseconds: 7_000_000_000)

    /// How long until the interface wants to be called, or nil when it does not.
    var nanosecondsToDeadline: UInt64? {
        interface.nextDeadline.map { $0.nanoseconds - now.nanoseconds }
    }

    var unansweredDatagramCount: UInt64 { interface.unansweredDatagramCount }
    var replacedDatagramCount: UInt64 { interface.replacedDatagramCount }

    /// An interface at the sample host's address.
    init(hasGateway: Bool = true, limits: InterfaceLimits? = InterfaceLimits()) throws {
        let configuration = InterfaceConfiguration(
            hardwareAddress: SampleNetwork.hardware(SampleNetwork.hostHardware),
            address: SampleNetwork.address(SampleNetwork.host), prefixLength: 24,
            gateway: hasGateway ? SampleNetwork.address(SampleNetwork.gateway) : nil)
        interface = IPv4Interface(configuration: try #require(configuration), limits: try #require(limits))
    }

    /// Moves the clock on.
    func wait(nanoseconds: UInt64) {
        now = MonotonicInstant(nanoseconds: now.nanoseconds + nanoseconds)
    }

    /// Gives the interface a packet from a frame.
    func receive(_ packet: [UInt8], as linkProtocol: LinkProtocol = .ipv4, groupAddressed: Bool = false) -> Reception {
        clearOutput()
        var span = output.mutableSpan
        return interface.receive(
            packet.span, as: linkProtocol, groupAddressed: groupAddressed, into: &span, now: now)
    }

    /// The reply the interface gives to a packet, or nil with a failure when it gives none.
    func reply(to packet: [UInt8], as linkProtocol: LinkProtocol = .ipv4) -> Sent? {
        let reception = receive(packet, as: linkProtocol)

        guard case .reply(let transmission) = reception else {
            Issue.record("expected a reply, got \(reception)")
            return nil
        }

        return sent(transmission)
    }

    /// Has the interface send a datagram.
    func send(
        _ payload: [UInt8], from port: UInt16 = 7, to address: [UInt8], _ destinationPort: UInt16 = 9
    ) -> SendOutcome {
        clearOutput()
        var span = output.mutableSpan
        return interface.send(
            payload.span, from: port, to: SampleNetwork.endpoint(address, destinationPort), into: &span, now: now)
    }

    /// Has the interface carry a TCP segment, or returns nil when it is lost.
    func sendSegment(_ segment: [UInt8], to address: [UInt8]) -> Sent? {
        clearOutput()
        var span = output.mutableSpan
        let transmission = interface.sendSegment(
            segment.span, to: SampleNetwork.address(address), into: &span, now: now)
        return transmission.map(sent)
    }

    func prepareRoute(to address: [UInt8]) -> RouteReadiness {
        interface.prepareRoute(to: SampleNetwork.address(address), now: now)
    }

    func doubtRoute(to address: [UInt8]) {
        interface.doubtRoute(to: SampleNetwork.address(address), now: now)
    }

    func takeRouteChange() -> Bool {
        interface.takeRouteChange()
    }

    /// Everything the interface has to send now, as its owner would take it.
    func drain() -> [Sent] {
        var packets: [Sent] = []

        while let transmission = nextTransmission() {
            packets.append(sent(transmission))
        }

        return packets
    }

    /// Has a neighbor ask for the interface's address, after which the interface knows its own.
    func introduce(_ address: [UInt8], _ hardware: [UInt8]) {
        let request = SamplePackets.arp(
            operation: 1, from: hardware, address, to: SampleNetwork.noStation, SampleNetwork.host)
        #expect(reply(to: request, as: .arp) != nil)
    }

    /// Has a neighbor answer the interface's request.
    func answer(_ address: [UInt8], _ hardware: [UInt8]) -> Reception {
        let reply = SamplePackets.arp(
            operation: 2, from: hardware, address, to: SampleNetwork.hostHardware, SampleNetwork.host)
        return receive(reply, as: .arp)
    }

    /// The packet a transmission describes, out of the output.
    func sent(_ transmission: Transmission) -> Sent {
        var destination = [UInt8](repeating: 0, count: HardwareAddress.byteCount)
        var span = destination.mutableSpan
        transmission.destination.store(into: &span)

        return Sent(
            destination: destination, linkProtocol: transmission.linkProtocol,
            packet: Array(output.prefix(transmission.byteCount)))
    }

    private func nextTransmission() -> Transmission? {
        clearOutput()
        var span = output.mutableSpan
        return interface.nextTransmission(into: &span, now: now)
    }

    private func clearOutput() {
        output = [UInt8](repeating: Self.filler, count: output.count)
    }
}
