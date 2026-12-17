/// The header of a UDP datagram (RFC 768, "Format"), and where the data it describes lies.
struct UDPHeader: Equatable {
    /// The bytes of the header.
    static let byteCount = 8

    /// Where the fields lie after the source port, in bytes.
    private static let destinationPortOffset = 2
    private static let lengthOffset = 4
    private static let checksumOffset = 6

    /// The checksum of a datagram whose sender computed none.
    private static let noChecksum: UInt16 = 0

    let sourcePort: UInt16
    let destinationPort: UInt16

    /// Where the data lies in the bytes the header starts.
    let payload: Range<Int>

    /// The header `bytes`, the data of an IPv4 datagram between these addresses, start with.
    ///
    /// - Throws: ``PacketError/truncated``, ``PacketError/invalidLength`` or
    ///   ``PacketError/badChecksum``.
    init(in bytes: Span<UInt8>, from source: IPv4Address, to destination: IPv4Address) throws(PacketError) {
        guard bytes.count >= Self.byteCount else {
            throw .truncated
        }

        let length = bytes.networkOrder(at: Self.lengthOffset, as: UInt16.self)
        let byteCount = Int(length)

        guard byteCount >= Self.byteCount else {
            throw .invalidLength
        }

        guard byteCount <= bytes.count else {
            throw .truncated
        }

        if bytes.networkOrder(at: Self.checksumOffset, as: UInt16.self) != Self.noChecksum {
            var checksum = Self.pseudoHeaderChecksum(from: source, to: destination, length: length)
            checksum.add(bytes.extracting(0..<byteCount))

            guard checksum.value == 0 else {
                throw .badChecksum
            }
        }

        sourcePort = bytes.networkOrder(at: 0)
        destinationPort = bytes.networkOrder(at: Self.destinationPortOffset)
        payload = Self.byteCount..<byteCount
    }

    /// The checksum with the addresses, the protocol and the length added, which guard against a
    /// datagram that came to the wrong host.
    private static func pseudoHeaderChecksum(
        from source: IPv4Address, to destination: IPv4Address, length: UInt16
    ) -> InternetChecksum {
        var checksum = InternetChecksum()
        checksum.add(source)
        checksum.add(destination)
        checksum.add(UInt16(IPv4Header.udp))
        checksum.add(length)
        return checksum
    }

    /// Stores at `offset` a datagram between two endpoints that carries `payload`.
    ///
    /// - Precondition: the header and the payload fit there, and their length in 16 bits.
    static func storeDatagram(
        _ payload: Span<UInt8>, from source: UDPEndpoint, to destination: UDPEndpoint,
        into bytes: inout MutableSpan<UInt8>, at offset: Int
    ) {
        let byteCount = Self.byteCount + payload.count
        let length = UInt16(byteCount)

        bytes.storeNetworkOrder(source.port, at: offset)
        bytes.storeNetworkOrder(destination.port, at: offset + destinationPortOffset)
        bytes.storeNetworkOrder(length, at: offset + lengthOffset)
        bytes.storeNetworkOrder(0 as UInt16, at: offset + checksumOffset)
        bytes.copy(payload, to: offset + Self.byteCount)

        // The checksum covers its own field as zero. One that comes out as zero is sent as all ones,
        // since zero says that there is none.
        var checksum = pseudoHeaderChecksum(from: source.address, to: destination.address, length: length)
        checksum.add(bytes.span.extracting(offset..<offset + byteCount))
        let value = checksum.value
        bytes.storeNetworkOrder(value == noChecksum ? UInt16.max : value, at: offset + checksumOffset)
    }
}
