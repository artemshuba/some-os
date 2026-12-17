import Ethernet
import IPv4
import Testing

/// Exercise the public APIs together. Only the test peer constructs packets by hand.
struct EthernetBoundaryTests {
    private static let header = EthernetFrame.headerBytes
    private static let peer = SampleNetwork.peer
    private static let host = SampleNetwork.host

    private func receive(_ frame: [UInt8], on bench: InterfaceBench) throws -> Reception {
        let parsed = EthernetFrame.header(frame.span)
        let header = try #require(parsed)
        let destination = try #require(HardwareAddress(rawValue: header.destination))
        let kind = try #require(LinkProtocol(rawValue: header.type))
        let payload = Array(frame.dropFirst(Self.header))
        return bench.receive(payload, as: kind, groupAddressed: destination.isGroup)
    }

    @Test func aPaddedARPReplyRoundTripsThroughTheTransmitLayout() throws {
        let bench = try InterfaceBench()
        let request = SamplePackets.arp(
            operation: 1, from: SampleNetwork.peerHardware, Self.peer, to: SampleNetwork.noStation, Self.host)
        let prefix = SampleNetwork.everyStation + SampleNetwork.peerHardware + [0x08, 0x06]
        let frame = prefix + request + [UInt8](repeating: 0xee, count: 18)
        guard case .reply(let reply) = try receive(frame, on: bench) else {
            Issue.record("missing ARP reply")
            return
        }

        let station = SampleNetwork.hardware(SampleNetwork.hostHardware)
        var page = [UInt8](repeating: 0, count: 4096)
        var bytes = page.mutableSpan
        EthernetFrame.writeHeader(
            to: &bytes, destination: reply.destination.rawValue, source: station.rawValue,
            type: reply.linkProtocol.rawValue)
        let packet = bench.sent(reply).packet
        for index in packet.indices { bytes[Self.header + index] = packet[index] }

        var dma = [UInt8](repeating: 0xaa, count: 4096)
        var target = dma.mutableSpan
        let count = VirtioNetHeader.transmit(
            page.span, offset: 0, length: max(60, Self.header + reply.byteCount), into: &target)
        let expected = SamplePackets.arp(
            operation: 2, from: SampleNetwork.hostHardware, Self.host, to: SampleNetwork.peerHardware, Self.peer)

        #expect(count == 72)
        #expect(Array(dma[12..<26]) == SampleNetwork.peerHardware + SampleNetwork.hostHardware + [0x08, 0x06])
        #expect(Array(dma[26..<54]) == expected)
        #expect(dma[54..<72].allSatisfy { $0 == 0 })
    }

    @Test(arguments: [0, 3, 1472])
    func aUDPRangeIsRelativeToTheIPPacket(byteCount: Int) throws {
        let bench = try InterfaceBench()
        let data = SamplePackets.data(byteCount)
        let udp = SamplePackets.udp(from: Self.peer, 7, to: Self.host, 9, data)
        let packet = SamplePackets.ipv4(SamplePackets.udp, from: Self.peer, to: Self.host, udp)
        var frame = SampleNetwork.hostHardware + SampleNetwork.peerHardware + [0x08, 0x00] + packet
        frame += [UInt8](repeating: 0xff, count: max(0, 60 - frame.count))

        #expect(EthernetFrame.fits(offset: 0, length: frame.count, capacity: 4096))
        guard case .datagram(let udp) = try receive(frame, on: bench) else {
            Issue.record("missing datagram")
            return
        }

        let lower = Self.header + udp.payload.lowerBound
        let upper = Self.header + udp.payload.upperBound
        #expect(Array(frame[lower..<upper]) == data)
    }
}
