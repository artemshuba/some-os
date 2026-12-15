/// Where the older revisions of one collection are.
///
/// They hang apart from the newest ones, so that letting some go changes no state a client committed.
struct CollectionHistoryRow: TreeRow {
    static var schema: Schema { Schema(name: "store.histories", version: 1) }

    /// The name and the flags.
    static var encodedByteCount: Int { StoreName.encodedByteCount + UInt64.encodedByteCount }

    /// The flag of a collection with older revisions, whose tree is the row's link.
    private static let revisionsFlag: UInt64 = 1

    /// The collection's name.
    let key: StoreName

    /// The tree of its older revisions; nil when it has none.
    let revisions: StoredLink?

    /// The collection `name`, whose older revisions are in the tree `revisions`.
    init(name: StoreName, revisions: StoredLink?) {
        key = name
        self.revisions = revisions
    }

    init(from decoder: inout LinkedDecoder) throws(ObjectError) {
        key = try decoder.readName()
        let flags = try decoder.readInteger(as: UInt64.self)

        guard flags & ~Self.revisionsFlag == 0 else {
            throw .damaged
        }

        revisions = flags & Self.revisionsFlag != 0 ? try decoder.readLink() : nil
    }

    func encode(into encoder: inout LinkedEncoder) {
        encoder.write(key)
        encoder.write(revisions == nil ? 0 : Self.revisionsFlag)

        if let revisions {
            encoder.write(revisions)
        }
    }
}
