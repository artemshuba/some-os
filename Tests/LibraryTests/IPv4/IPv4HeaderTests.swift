import Testing

@testable import IPv4

struct IPv4HeaderTests {
    private static let source = SampleNetwork.address(SampleNetwork.peer)
    private static let destination = SampleNetwork.address(SampleNetwork.host)

    /// A sound datagram with four bytes of data.
    private static let datagram = SamplePackets.ipv4(
        SamplePackets.udp, from: SampleNetwork.peer, to: SampleNetwork.host, [1, 2, 3, 4])

    /// The datagram with one field changed and the checksum made right again.
    private static func datagram(with byte: UInt8, at offset: Int) -> [UInt8] {
        var bytes = datagram
        bytes[offset] = byte
        bytes.replaceSubrange(10..<12, with: [0, 0])
        bytes.replaceSubrange(10..<12, with: SamplePackets.checksum(Array(bytes[..<20])))
        return bytes
    }

    @Test func aHeaderReadsBackFromItsFields() throws {
        let header = try IPv4Header(in: Self.datagram.span)

        #expect(header.source == Self.source)
        #expect(header.destination == Self.destination)
        #expect(header.transport == SamplePackets.udp)
        #expect(!header.isFragment)
        #expect(header.payload == 20..<24)
    }

    @Test func paddingAfterTheDatagramIsNotItsData() throws {
        let padded = Self.datagram + [UInt8](repeating: 0xaa, count: 22)

        #expect(try IPv4Header(in: padded.span).payload == 20..<24)
    }

    @Test func optionsArePassedOver() throws {
        let bytes = SamplePackets.ipv4(
            SamplePackets.udp, from: SampleNetwork.peer, to: SampleNetwork.host, options: [1, 1, 1, 0], [9])

        #expect(try IPv4Header(in: bytes.span).payload == 24..<25)
    }

    @Test(arguments: [(0x2000, true), (0x0001, true), (0x1fff, true), (0x4000, false), (0x0000, false)])
    func onlyMoreFragmentsOrAnOffsetMakeAFragment(word: Int, isFragment: Bool) throws {
        let bytes = SamplePackets.ipv4(
            SamplePackets.udp, from: SampleNetwork.peer, to: SampleNetwork.host, fragment: word, [1])

        #expect(try IPv4Header(in: bytes.span).isFragment == isFragment)
    }

    @Test func aHeaderThatContradictsItselfIsRefused() {
        #expect(throws: PacketError.unsupportedFormat, "version 6") {
            try IPv4Header(in: Self.datagram(with: 0x65, at: 0).span)
        }
        #expect(throws: PacketError.invalidLength, "a header of 16 bytes") {
            try IPv4Header(in: Self.datagram(with: 0x44, at: 0).span)
        }
        #expect(throws: PacketError.invalidLength, "a datagram shorter than its header") {
            try IPv4Header(in: Self.datagram(with: 19, at: 3).span)
        }
        #expect(throws: PacketError.truncated, "a datagram longer than the packet") {
            try IPv4Header(in: Self.datagram(with: 25, at: 3).span)
        }
        #expect(throws: PacketError.badChecksum) {
            var bytes = Self.datagram
            bytes[8] ^= 1
            _ = try IPv4Header(in: bytes.span)
        }
    }

    @Test func aWrittenHeaderIsTheOneAnotherHostWouldWrite() throws {
        var bytes = [UInt8](repeating: 0xee, count: 20)
        var span = bytes.mutableSpan
        IPv4Header(from: Self.source, to: Self.destination, transport: 17, payloadByteCount: 95)
            .store(into: &span)

        let start: [UInt8] = [0x45, 0, 0, 115, 0, 0, 0x40, 0, 64, 17]
        let end = SampleNetwork.peer + SampleNetwork.host
        #expect(bytes == start + SamplePackets.checksum(start + [0, 0] + end) + end)
    }
}
