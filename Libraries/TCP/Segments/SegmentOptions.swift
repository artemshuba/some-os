/// The options of a segment (RFC 9293, 3.2). Those this library does not know are passed over.
struct SegmentOptions: Equatable {
    /// The bytes the maximum segment size option takes, the only one this library writes.
    static let maximumSegmentSizeByteCount = 4

    /// The option kinds (RFC 9293, table 1).
    private static let endOfList: UInt8 = 0
    private static let noOperation: UInt8 = 1
    private static let maximumSegmentSize: UInt8 = 2

    /// The bytes every option but the two of a single byte starts with: its kind and its length.
    private static let prefixByteCount = 2

    /// The most data the sender takes in one segment, or nil when it does not say.
    private(set) var maximumSegmentSize: UInt16?

    /// The options that fill `bytes`, the part of a header after its fixed fields.
    ///
    /// - Throws: ``SegmentError/invalidOption``.
    init(in bytes: Span<UInt8>) throws(SegmentError) {
        var offset = 0

        while offset < bytes.count, bytes[offset] != Self.endOfList {
            guard bytes[offset] != Self.noOperation else {
                offset += 1
                continue
            }

            guard offset + Self.prefixByteCount <= bytes.count else {
                throw .invalidOption
            }

            let byteCount = Int(bytes[offset + 1])

            // A length of zero would never get past the option.
            guard byteCount >= Self.prefixByteCount, offset + byteCount <= bytes.count else {
                throw .invalidOption
            }

            if bytes[offset] == Self.maximumSegmentSize {
                guard byteCount == Self.maximumSegmentSizeByteCount else {
                    throw .invalidOption
                }

                maximumSegmentSize = bytes.networkOrder(at: offset + Self.prefixByteCount)
            }

            offset += byteCount
        }
    }

    /// Stores the maximum segment size option at `offset`.
    ///
    /// - Precondition: ``maximumSegmentSizeByteCount`` bytes fit there.
    static func store(maximumSegmentSize value: UInt16, into bytes: inout MutableSpan<UInt8>, at offset: Int) {
        bytes[offset] = maximumSegmentSize
        bytes[offset + 1] = UInt8(maximumSegmentSizeByteCount)
        bytes.storeNetworkOrder(value, at: offset + prefixByteCount)
    }
}
