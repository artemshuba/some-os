/// Where a value reads its encoding from, in the order ``ObjectEncoder`` wrote it.
///
/// What it reads came from a disk, so every read can find the bytes wrong, and says so with
/// ``ObjectError/damaged``; none of them traps.
public struct ObjectDecoder: ~Copyable {
    /// How many links were not read yet.
    var remainingLinkCount: Int { links.count - linkPosition }

    /// The payload.
    private let payload: [UInt8]

    /// The links.
    private let links: [Digest]

    /// How many bytes of the payload were read.
    private var position = 0

    /// How many links were read.
    private var linkPosition = 0

    /// A decoder of `payload` and `links`.
    init(payload: [UInt8], links: [Digest]) {
        self.payload = payload
        self.links = links
    }

    /// The next integer.
    public mutating func readInteger<Value: FixedWidthInteger>(
        as type: Value.Type = Value.self
    ) throws(ObjectError) -> Value {
        let range = try take(Value.bitWidth / UInt8.bitWidth)
        return payload.span.littleEndian(at: range.lowerBound)
    }

    /// The next truth value: a byte that is neither 1 nor 0 is none.
    public mutating func readBool() throws(ObjectError) -> Bool {
        switch try readInteger(as: UInt8.self) {
        case 0:
            return false
        case 1:
            return true
        default:
            throw .damaged
        }
    }

    /// The next text, which must be UTF-8.
    public mutating func readString() throws(ObjectError) -> String {
        guard let text = String(validating: try readBytes(), as: UTF8.self) else {
            throw .damaged
        }

        return text
    }

    /// The next run of bytes.
    public mutating func readBytes() throws(ObjectError) -> [UInt8] {
        let range = try take(Int(try readInteger(as: UInt32.self)))
        return Array(payload[range])
    }

    /// The next link, to an object expected to hold a `Value`.
    public mutating func readLink<Value: StoredValue>(
        to type: Value.Type = Value.self
    ) throws(ObjectError) -> ObjectID<Value> {
        ObjectID(try readLinkDigest())
    }

    /// The digest of the next link, whatever its object holds.
    mutating func readLinkDigest() throws(ObjectError) -> Digest {
        guard remainingLinkCount > 0 else {
            throw .damaged
        }

        linkPosition += 1
        return links[linkPosition - 1]
    }

    /// The next name.
    public mutating func readName() throws(ObjectError) -> StoreName {
        let range = try take(StoreName.byteCount)

        guard let name = StoreName(in: payload.span, at: range.lowerBound) else {
            throw .damaged
        }

        return name
    }

    /// The next digest in the payload, which is no link.
    public mutating func readDigest() throws(ObjectError) -> Digest {
        let range = try take(Digest.byteCount)
        return Digest(in: payload.span, at: range.lowerBound)
    }

    /// Checks that everything was read: what is left over is no part of the value.
    consuming func finish() throws(ObjectError) {
        guard position == payload.count, remainingLinkCount == 0 else {
            throw .damaged
        }
    }

    /// Passes over the next `byteCount` bytes of the payload, and returns where they lie.
    private mutating func take(_ byteCount: Int) throws(ObjectError) -> Range<Int> {
        guard byteCount <= payload.count - position else {
            throw .damaged
        }

        let range = position..<position + byteCount
        position += byteCount
        return range
    }
}
