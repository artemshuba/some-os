import StoreFormat

/// What a film is called: a typed value beside its bytes, which is renamed with them.
struct Title: Equatable, StoredValue {
    static var schema: Schema { Schema(name: "streamer.title", version: 1) }

    /// Which film it is.
    let number: UInt64

    /// The title of the film `number`.
    init(_ number: UInt64) {
        self.number = number
    }

    init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {
        number = try decoder.readInteger()
    }

    func encode(into encoder: inout ObjectEncoder) {
        encoder.write(number)
    }
}
