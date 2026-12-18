import StoreFormat

/// A value that differs from the others by its number alone: an object of one block.
struct Note: Equatable, StoredValue {
    static var schema: Schema { Schema(name: "hoarder.note", version: 1) }

    /// Which note it is.
    let number: UInt64

    /// The note `number`.
    init(_ number: Int) {
        self.number = UInt64(number)
    }

    init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {
        number = try decoder.readInteger()
    }

    func encode(into encoder: inout ObjectEncoder) {
        encoder.write(number)
    }
}
