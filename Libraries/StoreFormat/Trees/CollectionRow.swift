/// A collection as one state of the store has it: its newest revision.
public struct CollectionRow: TreeRow {
    static var schema: Schema { Schema(name: "store.collections", version: 1) }

    /// The name, the revision, the generation and the flags.
    static var encodedByteCount: Int { StoreName.encodedByteCount + 3 * UInt64.encodedByteCount }

    /// The flag of a revision with entries, whose tree is the row's link.
    private static let entriesFlag: UInt64 = 1

    /// The flag of a collection that keeps its older revisions.
    private static let historyFlag: UInt64 = 4

    /// The collection's name.
    let key: StoreName

    /// The newest revision, from 1 up.
    public let revision: UInt64

    /// The publication that made it the newest.
    let generation: UInt64

    /// Whether the collection keeps its older revisions, for good from its first commit.
    public let keepsHistory: Bool

    /// The revision's entries; nil when it has none.
    public let entries: StoredLink?

    /// The revision as the collection's history has it once another is the newest.
    var asHistory: HistoryRow { HistoryRow(revision: revision, generation: generation, entries: entries) }

    /// The collection `name` at `revision`, which publication `generation` made, with `entries`.
    init(name: StoreName, revision: UInt64, generation: UInt64, keepsHistory: Bool, entries: StoredLink?) {
        key = name
        self.revision = revision
        self.generation = generation
        self.keepsHistory = keepsHistory
        self.entries = entries
    }

    init(from decoder: inout LinkedDecoder) throws(ObjectError) {
        key = try decoder.readName()
        revision = try decoder.readInteger()
        generation = try decoder.readInteger()
        let flags = try decoder.readInteger(as: UInt64.self)

        // The next revision is one more.
        guard revision > 0, revision < .max, generation > Publication.firstGeneration,
            flags & ~(Self.entriesFlag | Self.historyFlag) == 0
        else {
            throw .damaged
        }

        keepsHistory = flags & Self.historyFlag != 0
        entries = flags & Self.entriesFlag != 0 ? try decoder.readLink() : nil
    }

    func encode(into encoder: inout LinkedEncoder) {
        encoder.write(key)
        encoder.write(revision)
        encoder.write(generation)
        encoder.write((entries == nil ? 0 : Self.entriesFlag) | (keepsHistory ? Self.historyFlag : 0))

        if let entries {
            encoder.write(entries)
        }
    }
}
