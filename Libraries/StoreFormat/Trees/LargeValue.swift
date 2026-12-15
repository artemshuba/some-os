/// What stands for a value too large for one object: its size, and the tree of its pieces.
///
/// Part of the store's format on the disk: never change how it is written.
struct LargeValue: Equatable, Sendable {
    /// What its object says it holds.
    static var schema: Schema { Schema(name: "store.large", version: 1) }

    /// What the object of one piece says it holds.
    static var chunkSchema: Schema { Schema(name: "store.chunk", version: 1) }

    /// The bytes of every piece but the last, which has from 1 to as many: what fits an object of the
    /// most blocks with its header and its seal.
    static var chunkByteCount: Int {
        StoreGeometry.maximumObjectByteCount - ObjectHeader.byteCount - ObjectSeal.byteCount
    }

    /// How many bytes the value has.
    let byteCount: UInt64

    /// Its pieces, none when it has no bytes.
    let chunks: StoredTree<ChunkRow>

    /// The value of `byteCount` bytes in `chunks`.
    init(byteCount: UInt64, chunks: StoredTree<ChunkRow>) {
        self.byteCount = byteCount
        self.chunks = chunks
    }

    /// The large value `object` stands for.
    ///
    /// - Throws: ``ObjectError`` when it stands for none.
    init(_ object: StoreObject) throws(ObjectError) {
        var decoder = try object.decoder(of: Self.schema)
        byteCount = try decoder.readInteger()
        chunks = StoredTree(root: byteCount > 0 ? try decoder.readLink() : nil)
        try decoder.finish()
    }

    /// The object that stands for the value.
    func encoded() -> StoreObject {
        var encoder = LinkedEncoder()
        encoder.write(byteCount)

        if let root = chunks.root {
            encoder.write(root)
        }

        return StoreObject(schema: Self.schema, encoder)
    }
}
