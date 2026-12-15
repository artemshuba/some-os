/// One older revision of a collection.
public struct HistoryRow: TreeRow {
    static var schema: Schema { Schema(name: "store.history", version: 1) }

    /// The revision, the generation and the flags, 64 bits each.
    static var encodedByteCount: Int { 3 * UInt64.encodedByteCount }

    /// The flag of a revision with entries, whose tree is the row's link.
    private static let entriesFlag: UInt64 = 1

    /// The publication that made the revision the newest, by which the revisions of all collections have
    /// one order.
    let generation: UInt64

    /// The revision's entries; nil when it has none.
    public let entries: StoredLink?

    /// The revision, from 1 up.
    let key: UInt64

    /// Revision `revision`, which publication `generation` made, with `entries`.
    init(revision: UInt64, generation: UInt64, entries: StoredLink?) {
        key = revision
        self.generation = generation
        self.entries = entries
    }

    init(from decoder: inout LinkedDecoder) throws(ObjectError) {
        key = try decoder.readInteger()
        generation = try decoder.readInteger()
        let flags = try decoder.readInteger(as: UInt64.self)

        guard key > 0, generation > Publication.firstGeneration, flags & ~Self.entriesFlag == 0 else {
            throw .damaged
        }

        entries = flags & Self.entriesFlag != 0 ? try decoder.readLink() : nil
    }

    func encode(into encoder: inout LinkedEncoder) {
        encoder.write(key)
        encoder.write(generation)
        encoder.write(entries == nil ? 0 : Self.entriesFlag)

        if let entries {
            encoder.write(entries)
        }
    }
}
