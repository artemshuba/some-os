/// One piece of a large value.
struct ChunkRow: TreeRow {
    static var schema: Schema { Schema(name: "store.chunks", version: 1) }

    static var encodedByteCount: Int { UInt64.encodedByteCount }

    /// Which piece it is, from 0 up, none left out.
    let key: UInt64

    /// The piece's object.
    let chunk: StoredLink

    /// Piece `index`, the object of `chunk`.
    init(index: UInt64, chunk: StoredLink) {
        key = index
        self.chunk = chunk
    }

    init(from decoder: inout LinkedDecoder) throws(ObjectError) {
        key = try decoder.readInteger()
        chunk = try decoder.readLink()
    }

    func encode(into encoder: inout LinkedEncoder) {
        encoder.write(key)
        encoder.write(chunk)
    }
}
