/// What a state of the store starts from: how many collections there are, and the tree of them.
struct HeadsRoot: Equatable, Sendable {
    /// What its object says it holds.
    static var schema: Schema { Schema(name: "store.root", version: 1) }

    /// The most collections of a store.
    static let maximumCollectionCount = 512

    /// How many collections there are.
    let collectionCount: Int

    /// The collections, each at its newest revision.
    let collections: StoredTree<CollectionRow>

    /// The root of `collections`, which has `collectionCount` rows.
    init(collectionCount: Int = 0, collections: StoredTree<CollectionRow> = StoredTree(root: nil)) {
        self.collectionCount = collectionCount
        self.collections = collections
    }

    /// The root `object` holds.
    ///
    /// - Throws: ``ObjectError`` when it holds none.
    init(_ object: StoreObject) throws(ObjectError) {
        var decoder = try object.decoder(of: Self.schema)
        let count = try decoder.readInteger(as: UInt64.self)

        guard count <= UInt64(Self.maximumCollectionCount) else {
            throw .damaged
        }

        collectionCount = Int(count)
        collections = StoredTree(root: count > 0 ? try decoder.readLink() : nil)
        try decoder.finish()
    }

    /// The object that holds the root.
    func encoded() -> StoreObject {
        var encoder = LinkedEncoder()
        encoder.write(UInt64(collectionCount))

        if let root = collections.root {
            encoder.write(root)
        }

        return StoreObject(schema: Self.schema, encoder)
    }
}
