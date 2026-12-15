/// One entry of a collection's revision: a name and the value it stands for.
struct EntryRow: TreeRow {
    static var schema: Schema { Schema(name: "store.entries", version: 1) }

    static var encodedByteCount: Int { StoreName.encodedByteCount }

    /// The entry's name.
    let key: StoreName

    /// The value's object, or a large value's.
    let value: StoredLink

    /// The entry `name`, which stands for `value`.
    init(name: StoreName, value: StoredLink) {
        key = name
        self.value = value
    }

    init(from decoder: inout LinkedDecoder) throws(ObjectError) {
        key = try decoder.readName()
        value = try decoder.readLink()
    }

    func encode(into encoder: inout LinkedEncoder) {
        encoder.write(key)
        encoder.write(value)
    }
}
