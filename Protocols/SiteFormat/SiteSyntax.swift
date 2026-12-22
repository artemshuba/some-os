/// What the path and the media type of a published file may look like. Both reach the head of a
/// response or are compared with the target of a request, so neither may hold a control character.
enum SiteSyntax {
    /// The longest path, in bytes.
    static let maximumPathByteCount = 255

    /// The longest media type, in bytes.
    static let maximumTypeByteCount = 127

    /// The slash every path starts with.
    static let slash: UInt8 = 0x2F

    /// The number sign, which starts a fragment: no request carries one.
    private static let numberSign: UInt8 = 0x23

    /// The percent sign, which starts an escape: the server compares paths byte for byte and decodes none.
    private static let percentSign: UInt8 = 0x25

    /// The question mark, which starts a query: the server drops it before it looks for a file.
    private static let questionMark: UInt8 = 0x3F

    /// Whether `bytes` are a path a request can name: a slash and at least one more visible ASCII character,
    /// none of which ends or escapes a path.
    static func isPath(_ bytes: [UInt8]) -> Bool {
        guard bytes.count > 1, bytes.count <= maximumPathByteCount, bytes.first == slash else {
            return false
        }

        return bytes.allSatisfy { byte in
            (0x21...0x7E).contains(byte) && byte != numberSign && byte != percentSign && byte != questionMark
        }
    }

    /// Whether `bytes` can stand as the value of `Content-Type`: visible ASCII characters and spaces.
    static func isMediaType(_ bytes: [UInt8]) -> Bool {
        !bytes.isEmpty && bytes.count <= maximumTypeByteCount && bytes.allSatisfy { (0x20...0x7E).contains($0) }
    }
}
