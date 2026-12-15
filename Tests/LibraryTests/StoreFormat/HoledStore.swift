import Testing

@testable import StoreFormat

/// A store with no two free blocks side by side: between any two of them lies a note that stays.
enum HoledStore {
    /// The collection of the notes.
    static var name: StoreName { "holes" }

    /// The note at the block `block`.
    static func note(_ block: Int) -> SampleDocument {
        SampleDocument(title: "at \(block)")
    }

    /// A disk of `blockCount` blocks with such a store, on which nothing happened yet. It has a hole of
    /// `holeBlockCount` blocks after each note.
    static func disk(blockCount: Int, holeBlockCount: Int = 1) async throws -> SimulatedDisk {
        let disk = SimulatedDisk.marked(blockCount: blockCount)
        var engine = try await disk.openEngine()
        var edits: [TreeEdit<EntryRow>] = []

        for block in stride(
            from: engine.space.layout.pool.lowerBound, to: engine.space.layout.pool.upperBound, by: holeBlockCount + 1)
        {
            if try await !engine.space.blocks.isTaken(block, on: engine.space.medium) {
                let link = try await place(note(block), at: block, in: &engine.space)
                edits.append(.put(EntryRow(name: StoreName(stringLiteral: "note \(block)"), value: link)))
            }
        }

        _ = try await engine.commit(edits, onto: nil, of: name)
        return SimulatedDisk(disk.blocks)
    }

    /// Writes `document`, which takes a block, to the free block `block`.
    private static func place(
        _ document: SampleDocument,
        at block: Int,
        in space: inout ObjectSpace<SimulatedMedium>
    ) async throws -> StoredLink {
        let contents = try ObjectContents(encoding: document)
        var bytes = StoreEngine.buffer(of: contents).bytes
        let places = LocationPair(primary: Locator(block: block, blockCount: 1, hasLinks: false))
        var span = bytes.mutableSpan
        ObjectSeal.store(places, links: [], after: contents.header, into: &span)
        try await space.blocks.take(block..<block + 1, on: space.medium)
        try space.medium.disk.write(bytes, at: block)
        return StoredLink(digest: contents.digest, places: places)
    }
}
