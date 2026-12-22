/// Where a value writes its encoding: its payload, byte after byte, and its links to other objects,
/// which the object lists apart from the payload.
///
/// Integers take their own size, the least significant byte first. Text and runs of bytes start with
/// their length, 32 bits. Nothing says what was written: the reader reads the same things in the same
/// order.
public struct ObjectEncoder: ~Copyable {
    /// The payload so far.
    private(set) var payload: [UInt8] = []

    /// The links so far.
    private(set) var links: [Digest] = []

    /// An encoder nothing was written to.
    init() {}

    /// Writes `value`, its least significant byte first.
    public mutating func write<Value: FixedWidthInteger>(_ value: Value) {
        for index in 0..<Value.bitWidth / UInt8.bitWidth {
            payload.append(UInt8(truncatingIfNeeded: value >> (index * UInt8.bitWidth)))
        }
    }

    /// Writes `value` as one byte, 1 or 0.
    public mutating func write(_ value: Bool) {
        payload.append(value ? 1 : 0)
    }

    /// Writes `text`: its length in bytes of UTF-8, then the bytes.
    public mutating func write(_ text: String) {
        write(UInt32(truncatingIfNeeded: text.utf8.count))
        payload.append(contentsOf: text.utf8)
    }

    /// Writes `bytes`: how many they are, then the bytes.
    public mutating func write(_ bytes: [UInt8]) {
        write(UInt32(truncatingIfNeeded: bytes.count))
        payload.append(contentsOf: bytes)
    }

    /// Writes a link to `object`.
    public mutating func write<Value: StoredValue>(_ object: ObjectID<Value>) {
        write(link: object.digest)
    }

    /// Writes a link to the object of `digest`, whatever it holds.
    mutating func write(link digest: Digest) {
        links.append(digest)
    }

    /// Writes `name`, 32 bytes.
    public mutating func write(_ name: StoreName) {
        var bytes = InlineArray<32, UInt8>(repeating: 0)
        var span = bytes.mutableSpan
        name.store(into: &span, at: 0)
        append(bytes.span)
    }

    /// Writes `digest`'s bytes into the payload, where they are no link.
    public mutating func write(_ digest: Digest) {
        var bytes = InlineArray<32, UInt8>(repeating: 0)
        var span = bytes.mutableSpan
        digest.store(into: &span, at: 0)
        append(bytes.span)
    }

    /// Adds `bytes` to the payload as they are.
    private mutating func append(_ bytes: Span<UInt8>) {
        for index in bytes.indices {
            payload.append(bytes[index])
        }
    }
}
