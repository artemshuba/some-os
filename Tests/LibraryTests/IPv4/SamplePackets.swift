/// Packets as another host would make them, built byte by byte and without the library, so that a
/// mistake it makes both ways shows.
enum SamplePackets {
    /// The numbers of the protocols in an IPv4 header.
    static let icmp: UInt8 = 1
    static let tcp: UInt8 = 6
    static let udp: UInt8 = 17

    /// The checksum of `bytes`, found by the remainder of their sum, which the folding of carries
    /// amounts to (RFC 1071, section 1).
    static func checksum(_ bytes: [UInt8]) -> [UInt8] {
        let padded = bytes + [UInt8](repeating: 0, count: bytes.count % 2)
        let sum = stride(from: 0, to: padded.count, by: 2).reduce(0) { sum, index in
            sum + Int(padded[index]) * 256 + Int(padded[index + 1])
        }
        let remainder = sum % 0xffff
        return bigEndian(0xffff - (remainder == 0 && sum > 0 ? 0xffff : remainder))
    }

    /// The two bytes of `value`, the most significant first.
    static func bigEndian(_ value: Int) -> [UInt8] {
        [UInt8(value >> 8 & 0xff), UInt8(value & 0xff)]
    }

    /// An ARP packet for IPv4 over Ethernet.
    static func arp(
        operation: Int, from senderHardware: [UInt8], _ senderAddress: [UInt8], to targetHardware: [UInt8],
        _ targetAddress: [UInt8]
    ) -> [UInt8] {
        [0, 1, 8, 0, 6, 4] + bigEndian(operation) + senderHardware + senderAddress + targetHardware + targetAddress
    }

    /// An IPv4 datagram. `fragment` is the word with the flags and the offset.
    static func ipv4(
        _ transport: UInt8, from source: [UInt8], to destination: [UInt8], options: [UInt8] = [],
        fragment: Int = 0, _ payload: [UInt8]
    ) -> [UInt8] {
        let headerByteCount = 20 + options.count
        let start = [0x40 | UInt8(headerByteCount / 4), 0] + bigEndian(headerByteCount + payload.count)
        let middle = [0xbe, 0xef] + bigEndian(fragment) + [61, transport]
        let end = source + destination + options
        return start + middle + checksum(start + middle + [0, 0] + end) + end + payload
    }

    /// An ICMP message with the identifier and the sequence number of an Echo.
    static func echo(type: UInt8 = 8, code: UInt8 = 0, _ data: [UInt8]) -> [UInt8] {
        let rest: [UInt8] = [0x12, 0x34, 0x00, 0x07] + data
        return [type, code] + checksum([type, code, 0, 0] + rest) + rest
    }

    /// A UDP datagram between these hosts.
    static func udp(
        from source: [UInt8], _ sourcePort: Int, to destination: [UInt8], _ destinationPort: Int, _ data: [UInt8]
    ) -> [UInt8] {
        let length = bigEndian(8 + data.count)
        let ports = bigEndian(sourcePort) + bigEndian(destinationPort)
        let sum = checksum(source + destination + [0, udp] + length + ports + length + [0, 0] + data)
        return ports + length + (sum == [0, 0] ? [0xff, 0xff] : sum) + data
    }

    /// A TCP segment between these hosts: a header of 20 bytes with nothing but its checksum set, and data.
    static func segment(from source: [UInt8], to destination: [UInt8], _ data: [UInt8] = []) -> [UInt8] {
        var bytes = [UInt8](repeating: 0x5a, count: 20) + data
        bytes.replaceSubrange(16..<18, with: [0, 0])
        bytes.replaceSubrange(
            16..<18, with: checksum(source + destination + [0, tcp] + bigEndian(bytes.count) + bytes))
        return bytes
    }

    /// `count` bytes that differ from their neighbors.
    static func data(_ count: Int) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 11) }
    }
}
