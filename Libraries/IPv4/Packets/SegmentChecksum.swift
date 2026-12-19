/// The checksum of a TCP segment, which covers the addresses of the datagram that carries it
/// (RFC 9293, 3.1). The rest of the segment is another library's.
enum SegmentChecksum {
    /// The bytes of the shortest segment, a header without options.
    static let leastSegmentByteCount = 20

    /// Where the checksum lies in a segment.
    private static let offset = 16

    /// Whether the checksum of `segment` is right for a datagram between these hosts. Every segment has
    /// one: unlike in UDP, zero means nothing special.
    static func isRight(in segment: Span<UInt8>, from source: IPv4Address, to destination: IPv4Address) -> Bool {
        value(of: segment, from: source, to: destination) == 0
    }

    /// Stores the checksum of the segment in `range` of `bytes`, whose own field is zero.
    static func store(
        into bytes: inout MutableSpan<UInt8>, at range: Range<Int>, from source: IPv4Address,
        to destination: IPv4Address
    ) {
        let checksum = value(of: bytes.span.extracting(range), from: source, to: destination)
        bytes.storeNetworkOrder(checksum, at: range.lowerBound + offset)
    }

    private static func value(
        of segment: Span<UInt8>, from source: IPv4Address, to destination: IPv4Address
    ) -> UInt16 {
        var checksum = InternetChecksum()
        checksum.add(source)
        checksum.add(destination)
        checksum.add(UInt16(IPv4Header.tcp))
        checksum.add(UInt16(segment.count))
        checksum.add(segment)

        return checksum.value
    }
}
