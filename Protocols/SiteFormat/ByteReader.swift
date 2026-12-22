/// Reads the fields of a publication's head and list in their order.
struct ByteReader {
    /// How many bytes were not read yet.
    var remainingByteCount: Int { bytes.count - position }

    private let bytes: [UInt8]
    private var position = 0

    /// A reader at the start of `bytes`.
    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    /// The next integer, its least significant byte first; nil when the bytes end before it does.
    mutating func readInteger<Value: FixedWidthInteger>(as type: Value.Type = Value.self) -> Value? {
        guard let field = readBytes(Value.bitWidth / UInt8.bitWidth) else {
            return nil
        }

        return field.reversed().reduce(0) { $0 << UInt8.bitWidth | Value(truncatingIfNeeded: $1) }
    }

    /// The next `count` bytes; nil when there are fewer.
    mutating func readBytes(_ count: Int) -> [UInt8]? {
        guard count <= remainingByteCount else {
            return nil
        }

        defer { position += count }
        return Array(bytes[position..<position + count])
    }
}
