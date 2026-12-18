import StoreFormat

/// A value of four blocks, that differs from the others by its number alone.
struct Leaf: Equatable, StoredValue {
    static var schema: Schema { Schema(name: "churner.leaf", version: 1) }

    /// The bytes it is filled up with, so that few leaves fill a store.
    private static let fillingByteCount = 14_000

    /// Which leaf it is.
    let number: UInt64

    /// The leaf `number`.
    init(_ number: Int) {
        self.number = UInt64(number)
    }

    init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {
        number = try decoder.readInteger()
        _ = try decoder.readBytes()
    }

    func encode(into encoder: inout ObjectEncoder) {
        encoder.write(number)
        encoder.write([UInt8](repeating: UInt8(truncatingIfNeeded: number), count: Self.fillingByteCount))
    }
}
