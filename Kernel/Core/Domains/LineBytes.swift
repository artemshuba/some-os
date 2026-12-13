import Support

/// A line of text as bytes, with its line ending: what a console capability puts in its channel.
struct LineBytes: ByteSource {
    /// The byte that ends a line.
    private static let lineFeed = UInt8(ascii: "\n")

    /// The line's bytes, then the line ending.
    private let bytes: [UInt8]

    var byteCount: Int {
        bytes.count
    }

    init(_ line: String) {
        bytes = Array(line.utf8) + [Self.lineFeed]
    }

    func byte(at offset: Int) -> UInt8 {
        bytes[offset]
    }
}
