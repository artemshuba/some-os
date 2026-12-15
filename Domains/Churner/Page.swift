import StoreFormat

/// A value of several blocks that says which revision it was committed in.
struct Page: Equatable, StoredValue {
    static var schema: Schema { Schema(name: "churner.page", version: 1) }

    /// The bytes it is filled up with: it takes three blocks.
    private static let fillingByteCount = 9_000

    /// The revision's number.
    let revision: UInt64

    /// The page for the revision `revision`.
    init(of revision: UInt64) {
        self.revision = revision
    }

    init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {
        revision = try decoder.readInteger()
        _ = try decoder.readBytes()
    }

    func encode(into encoder: inout ObjectEncoder) {
        encoder.write(revision)
        encoder.write([UInt8](repeating: UInt8(truncatingIfNeeded: revision), count: Self.fillingByteCount))
    }
}
