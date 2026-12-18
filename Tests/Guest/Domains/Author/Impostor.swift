import StoreFormat

/// A value whose type has a name of the store's own, which no client may store: an object like it could
/// pass for the store's root.
struct Impostor: StoredValue {
    static var schema: Schema { Schema(name: "store.root", version: 1) }

    init() {}

    init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {}

    func encode(into encoder: inout ObjectEncoder) {}
}
