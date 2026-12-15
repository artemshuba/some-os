/// What the rows of a tree are in the order of.
protocol TreeKey: BitwiseCopyable, Comparable, Sendable {
    /// The bytes a key takes in the format.
    static var encodedByteCount: Int { get }

    /// The key `decoder` reads.
    init(from decoder: inout LinkedDecoder) throws(ObjectError)

    /// Writes the key to `encoder`.
    func encode(into encoder: inout LinkedEncoder)
}

extension StoreName: TreeKey {
    static var encodedByteCount: Int { byteCount }

    init(from decoder: inout LinkedDecoder) throws(ObjectError) {
        self = try decoder.readName()
    }

    func encode(into encoder: inout LinkedEncoder) {
        encoder.write(self)
    }
}

extension UInt64: TreeKey {
    static var encodedByteCount: Int { bitWidth / UInt8.bitWidth }

    init(from decoder: inout LinkedDecoder) throws(ObjectError) {
        self = try decoder.readInteger()
    }

    func encode(into encoder: inout LinkedEncoder) {
        encoder.write(self)
    }
}
