/// The header of an IPv4 datagram (RFC 791, 3.1), and where the data it describes lies.
///
/// Options are passed over: their bytes count as the header's, and their meaning is ignored.
struct IPv4Header: Equatable {
    /// The bytes of a header without options, the only one this library writes.
    static let byteCount = 20

    /// The numbers of the protocols carried (IANA, "Protocol Numbers").
    static let icmp: UInt8 = 1
    static let tcp: UInt8 = 6
    static let udp: UInt8 = 17

    /// The version in the first byte's upper half.
    private static let version: UInt8 = 4

    /// The lower half of the first byte: the header's length in 32-bit words, `IHL`.
    private static let headerLengthMask: UInt8 = 0x0f

    /// The bytes of one of those words.
    private static let wordByteCount = 4

    /// Where the fields lie after the first byte, in bytes.
    private static let serviceOffset = 1
    private static let totalLengthOffset = 2
    private static let identificationOffset = 4
    private static let fragmentOffset = 6
    private static let timeToLiveOffset = 8
    private static let protocolOffset = 9
    private static let checksumOffset = 10
    private static let sourceOffset = 12
    private static let destinationOffset = 16

    /// The bits of the fragment's word that only a fragment has: "more fragments" and the offset.
    private static let fragmentMask: UInt16 = 0x3fff

    /// The bit that forbids routers to fragment, `DF`.
    private static let doNotFragment: UInt16 = 0x4000

    /// How many routers a datagram may pass: the recommended default (IANA, "IPv4
    /// Parameters", IP Time to Live Parameter).
    private static let defaultTimeToLive: UInt8 = 64

    let source: IPv4Address
    let destination: IPv4Address

    /// The number of the protocol carried.
    let transport: UInt8

    /// Whether this is a part of a larger datagram.
    let isFragment: Bool

    /// Where the data lies in the bytes the header starts. What follows it is padding.
    let payload: Range<Int>

    /// The header of a whole datagram that carries `payloadByteCount` bytes.
    init(from source: IPv4Address, to destination: IPv4Address, transport: UInt8, payloadByteCount: Int) {
        self.source = source
        self.destination = destination
        self.transport = transport
        isFragment = false
        payload = Self.byteCount..<Self.byteCount + payloadByteCount
    }

    /// The header `bytes` start with, its data inside them.
    ///
    /// - Throws: ``PacketError/truncated``, ``PacketError/unsupportedFormat``,
    ///   ``PacketError/invalidLength`` or ``PacketError/badChecksum``.
    init(in bytes: Span<UInt8>) throws(PacketError) {
        guard bytes.count >= Self.byteCount else {
            throw .truncated
        }

        guard bytes[0] >> 4 == Self.version else {
            throw .unsupportedFormat
        }

        let headerByteCount = Int(bytes[0] & Self.headerLengthMask) * Self.wordByteCount
        let totalByteCount = Int(bytes.networkOrder(at: Self.totalLengthOffset, as: UInt16.self))

        guard headerByteCount >= Self.byteCount, totalByteCount >= headerByteCount else {
            throw .invalidLength
        }

        guard totalByteCount <= bytes.count else {
            throw .truncated
        }

        var checksum = InternetChecksum()
        checksum.add(bytes.extracting(0..<headerByteCount))

        guard checksum.value == 0 else {
            throw .badChecksum
        }

        source = IPv4Address(rawValue: bytes.networkOrder(at: Self.sourceOffset))
        destination = IPv4Address(rawValue: bytes.networkOrder(at: Self.destinationOffset))
        transport = bytes[Self.protocolOffset]
        isFragment = bytes.networkOrder(at: Self.fragmentOffset, as: UInt16.self) & Self.fragmentMask != 0
        payload = headerByteCount..<totalByteCount
    }

    /// Stores the header of a whole datagram at the start of `bytes`.
    ///
    /// The datagram may not be fragmented, so its identification says nothing and stays zero
    /// (RFC 6864, 4.1).
    ///
    /// - Precondition: ``byteCount`` bytes fit there, and the datagram's length in 16 bits.
    func store(into bytes: inout MutableSpan<UInt8>) {
        bytes[0] = Self.version << 4 | UInt8(Self.byteCount / Self.wordByteCount)
        bytes[Self.serviceOffset] = 0
        bytes.storeNetworkOrder(UInt16(payload.upperBound), at: Self.totalLengthOffset)
        bytes.storeNetworkOrder(0 as UInt16, at: Self.identificationOffset)
        bytes.storeNetworkOrder(Self.doNotFragment, at: Self.fragmentOffset)
        bytes[Self.timeToLiveOffset] = Self.defaultTimeToLive
        bytes[Self.protocolOffset] = transport
        bytes.storeNetworkOrder(0 as UInt16, at: Self.checksumOffset)
        bytes.storeNetworkOrder(source.rawValue, at: Self.sourceOffset)
        bytes.storeNetworkOrder(destination.rawValue, at: Self.destinationOffset)

        // The checksum covers its own field as zero.
        var checksum = InternetChecksum()
        checksum.add(bytes.span.extracting(0..<Self.byteCount))
        bytes.storeNetworkOrder(checksum.value, at: Self.checksumOffset)
    }
}
