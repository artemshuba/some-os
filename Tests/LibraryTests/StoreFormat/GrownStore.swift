import Testing

@testable import StoreFormat

/// Stores whose trees have grown tall, made at once: committing their rows one by one takes hours.
struct GrownStore {
    /// How many rows each tree has.
    struct Size {
        /// The entries of every revision of the notes.
        let entryCount: Int

        /// The older revisions of the notes.
        let revisionCount: Int

        /// The collections, the notes among them, which all keep their history.
        let collectionCount: Int
    }

    /// The collection of which the sizes say how many entries and revisions it has.
    static var notes: StoreName { "notes" }

    /// The name of entry `number` of the notes.
    static func entry(_ number: Int) -> StoreName {
        StoreName(stringLiteral: "entry \(1_000_000 + number)")
    }

    /// A disk of `blockCount` blocks, with a store in its second generation that has `size`, both copies
    /// of everything as close together as they go.
    static func disk(blockCount: Int, size: Size) async throws -> SimulatedDisk {
        let disk = SimulatedDisk.marked(blockCount: blockCount)
        var opened = try await StoreOpening.open(
            SimulatedMedium(disk: disk), provision: .fresh(firstBlock: SimulatedDisk.firstBlock),
            keepsCopiesTogether: true)
        let first = opened.current
        let value = TreeSpace.link(1)

        let entries = try await StoredTree<EntryRow>(root: nil).applying(
            (0..<size.entryCount).map { .put(EntryRow(name: entry($0), value: value)) }, in: &opened.space)

        let older = (1...size.revisionCount).map { number in
            TreeEdit.put(
                HistoryRow(revision: UInt64(number), generation: UInt64(number) + 1, entries: entries.root))
        }

        // The newest one apart, which divides the last leaf if it was full: the next commit then has room.
        let packed = try await StoredTree<HistoryRow>(root: nil).applying(Array(older.dropLast()), in: &opened.space)
        let revisions = try await packed.applying(older.suffix(1), in: &opened.space)

        // The others are named before and after the notes, so that these are in the middle.
        let others = (1..<size.collectionCount).map { number in
            StoreName(stringLiteral: "\(number % 2 == 0 ? "a" : "z") \(1000 + number)")
        }
        let names = (others + [notes]).sorted()
        let collections = try await StoredTree<CollectionRow>(root: nil).applying(
            names.map { name in
                .put(
                    CollectionRow(
                        name: name, revision: name == notes ? UInt64(size.revisionCount) + 1 : 1, generation: 2,
                        keepsHistory: true, entries: entries.root))
            }, in: &opened.space)
        let histories = try await StoredTree<CollectionHistoryRow>(root: nil).applying(
            names.map { .put(CollectionHistoryRow(name: $0, revisions: $0 == notes ? revisions.root : nil)) },
            in: &opened.space)

        let root = HeadsRoot(collectionCount: names.count, collections: collections)
        let heads = try await opened.space.place(root.encoded())
        let map = try await opened.space.blocks.write(to: opened.space.medium)
        try await opened.space.medium.flush()
        try await opened.space.write(
            Publication(
                generation: 2, blockCount: blockCount, freeBlockCount: opened.space.blocks.freeBlockCount,
                sweptFreeBlockCount: first.sweptFreeBlockCount, map: map, predecessor: first.checksum,
                state: UserState(generation: 2, heads: heads), previousState: first.state,
                histories: histories.root))
        try await opened.space.medium.flush()
        return disk
    }
}
