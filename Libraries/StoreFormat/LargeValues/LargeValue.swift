/// What stands for a value too large for one object: its size, and the tree of its pieces.
///
/// It never changes. Writing to it gives another, which shares with it every piece that stayed as it was.
///
/// Part of the store's format on the disk: never change how it is written.
public struct LargeValue: Equatable, Sendable {
    /// The value of no bytes.
    public static var empty: LargeValue { LargeValue(byteCount: 0, chunks: StoredTree(root: nil)) }

    /// The most bytes one call reads or writes: as many as a piece has, so they lie in two at most.
    public static var maximumTransferByteCount: Int { chunkByteCount }

    /// What its object says it holds.
    static var schema: Schema { Schema(name: "store.large", version: 1) }

    /// What the object of one piece says it holds.
    static var chunkSchema: Schema { Schema(name: "store.chunk", version: 1) }

    /// The bytes of every piece but the last, which has from 1 to as many: what fits an object of the
    /// most blocks with its header and its seal.
    static var chunkByteCount: Int { StoreGeometry.maximumObjectByteCount - ObjectHeader.byteCount }

    /// How many bytes the value has.
    public let byteCount: UInt64

    /// Its pieces, none when it has no bytes.
    let chunks: StoredTree<ChunkRow>

    /// How many pieces it has.
    var chunkCount: UInt64 { Self.chunkCount(forByteCount: byteCount) }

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

    /// How many pieces a value of `byteCount` bytes has.
    static func chunkCount(forByteCount byteCount: UInt64) -> UInt64 {
        let size = UInt64(chunkByteCount)
        return byteCount / size + (byteCount % size > 0 ? 1 : 0)
    }

    /// How many bytes piece `index` of a value of `byteCount` bytes has; 0 when it has no such piece.
    static func byteCount(ofChunk index: UInt64, in byteCount: UInt64) -> Int {
        let size = UInt64(chunkByteCount)
        let count = byteCount / size

        if index < count {
            return chunkByteCount
        }

        return index == count ? Int(byteCount % size) : 0
    }

    /// How many of `count` bytes from `offset` on the value has: fewer at its end, and none past it.
    public func readableByteCount(_ count: Int, at offset: UInt64) -> Int {
        offset < byteCount ? Int(min(UInt64(count), byteCount - offset)) : 0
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
