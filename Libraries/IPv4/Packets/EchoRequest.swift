/// An ICMP Echo Request (RFC 792, "Echo or Echo Reply Message"), which every host answers with the
/// bytes it brought (RFC 1122, 3.2.2.6).
enum EchoRequest {
    /// The bytes before the data: type, code, checksum, identifier and sequence number.
    private static let headerByteCount = 8

    /// Where the checksum lies, in bytes.
    private static let checksumOffset = 2

    /// The types of a request and of a reply. The code, the byte after the type, is zero in both.
    private static let requestType: UInt8 = 8
    private static let replyType: UInt8 = 0

    /// Whether the ICMP message in `bytes` is an Echo Request. It may be a sound message of another
    /// type.
    ///
    /// - Throws: ``PacketError/truncated`` or ``PacketError/badChecksum``.
    static func isRequest(_ bytes: Span<UInt8>) throws(PacketError) -> Bool {
        guard bytes.count >= headerByteCount else {
            throw .truncated
        }

        var checksum = InternetChecksum()
        checksum.add(bytes)

        guard checksum.value == 0 else {
            throw .badChecksum
        }

        return bytes[0] == requestType && bytes[1] == 0
    }

    /// Stores the reply to `request` at `offset`: the same message with a reply's type.
    ///
    /// - Precondition: `request` passed ``isRequest(_:)``, and as many bytes fit at `offset`.
    static func storeReply(to request: Span<UInt8>, into bytes: inout MutableSpan<UInt8>, at offset: Int) {
        bytes.copy(request, to: offset)
        bytes[offset] = replyType
        bytes.storeNetworkOrder(0 as UInt16, at: offset + checksumOffset)

        // The checksum covers its own field as zero.
        var checksum = InternetChecksum()
        checksum.add(bytes.span.extracting(offset..<offset + request.count))
        bytes.storeNetworkOrder(checksum.value, at: offset + checksumOffset)
    }
}
