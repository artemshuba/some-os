/// A segment as another host would make or read it, byte by byte and without the library, so that a
/// mistake it makes both ways shows.
struct SampleSegment: Equatable {
    /// The control bits, as they stand in the header's byte of them.
    struct Bits: OptionSet {
        static let finish = Bits(rawValue: 0x01)
        static let synchronize = Bits(rawValue: 0x02)
        static let reset = Bits(rawValue: 0x04)
        static let push = Bits(rawValue: 0x08)
        static let acknowledge = Bits(rawValue: 0x10)
        static let urgent = Bits(rawValue: 0x20)

        let rawValue: UInt8
    }

    /// The ports of the two hosts in every test.
    static let peerPort = 50_000
    static let hostPort = 8_080

    var sourcePort = peerPort
    var destinationPort = hostPort
    var sequence: UInt32 = 0
    var acknowledgment: UInt32 = 0
    var bits: Bits = []
    var window = 0
    var checksum = 0
    var options: [UInt8] = []
    var payload: [UInt8] = []

    /// The segment's bytes. Options fill whole words.
    var bytes: [UInt8] {
        let headerWordCount = 5 + options.count / 4
        let numbers = Self.bigEndian(sequence, count: 4) + Self.bigEndian(acknowledgment, count: 4)
        let ports = Self.bigEndian(UInt32(sourcePort), count: 2) + Self.bigEndian(UInt32(destinationPort), count: 2)
        let control = [UInt8(headerWordCount << 4), bits.rawValue] + Self.bigEndian(UInt32(window), count: 2)
        return ports + numbers + control + Self.bigEndian(UInt32(checksum), count: 2) + [0, 0] + options + payload
    }

    /// The option that names the most data in one segment.
    static func maximumSegmentSize(_ value: Int) -> [UInt8] {
        [2, 4] + bigEndian(UInt32(value), count: 2)
    }

    /// `count` bytes that differ from their neighbors, the ones a stream has from `offset` on.
    static func data(_ count: Int, from offset: Int = 0) -> [UInt8] {
        (offset..<offset + count).map { UInt8($0 * 7 % 251) }
    }

    private static func bigEndian(_ value: UInt32, count: Int) -> [UInt8] {
        (0..<count).reversed().map { UInt8(value >> ($0 * 8) & 0xff) }
    }

    private static func integer(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        bytes.reduce(0) { $0 << 8 | UInt32($1) }
    }
}

extension SampleSegment {
    /// Reads a whole segment.
    init(reading bytes: [UInt8]) {
        let headerByteCount = Int(bytes[12] >> 4) * 4
        sourcePort = Int(Self.integer(bytes[0..<2]))
        destinationPort = Int(Self.integer(bytes[2..<4]))
        sequence = Self.integer(bytes[4..<8])
        acknowledgment = Self.integer(bytes[8..<12])
        bits = Bits(rawValue: bytes[13])
        window = Int(Self.integer(bytes[14..<16]))
        checksum = Int(Self.integer(bytes[16..<18]))
        options = Array(bytes[20..<headerByteCount])
        payload = Array(bytes[headerByteCount...])
    }
}
