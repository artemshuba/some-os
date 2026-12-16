import Testing

@testable import StoreFormat

/// Stores from the smallest to the largest: what a commit and an opening cost, and that every block of
/// them is found.
struct StoreSizeTests {
    /// What a commit to a store of some size writes.
    struct Cost: Sendable {
        /// The store's blocks.
        let blockCount: Int

        /// The entries and the older revisions of the notes, and the collections.
        let rowCounts: [Int]

        /// The levels of the entries, the history, the collections and the histories.
        let levelCounts: [Int]

        /// The blocks that replacing one entry writes.
        let writeCount: Int
    }

    /// The demonstration's store, 64 GiB and 1 TiB, with trees that have grown with them.
    private static let costs = [
        Cost(blockCount: 768, rowCounts: [10, 10, 10], levelCounts: [1, 1, 1, 1], writeCount: 15),
        Cost(blockCount: 1 << 24, rowCounts: [100, 100, 30], levelCounts: [2, 2, 1, 1], writeCount: 23),
        Cost(blockCount: 1 << 28, rowCounts: [120_000, 280_000, 60], levelCounts: [4, 4, 2, 2], writeCount: 35),
    ]

    /// How many blocks were written since the first `count` events of `disk`, and how many flushes.
    private static func work(on disk: SimulatedDisk, after count: Int) -> (writes: Int, flushes: Int) {
        disk.events[count...].reduce(into: (0, 0)) { work, event in
            switch event {
            case .write: work.0 += 1
            case .flush: work.1 += 1
            case .commitAnswered, .damage: break
            }
        }
    }

    /// The whole price of a small change, whatever the store's size: its value, a path in each tree, the
    /// maps above one zone and the two superblocks. Opening reads no map at all.
    @Test(arguments: costs)
    func replacingOneEntryWritesItsPathsAndNothingElse(cost: Cost) async throws {
        let size = GrownStore.Size(
            entryCount: cost.rowCounts[0], revisionCount: cost.rowCounts[1], collectionCount: cost.rowCounts[2])
        let disk = try await GrownStore.disk(blockCount: cost.blockCount, size: size)
        let requests = disk.requestCount
        var events = disk.events.count
        var engine = try await disk.openEngine(keepsCopiesTogether: true)
        #expect(disk.requestCount - requests <= 12, "six publications, a flush and at most five roots")
        #expect(Self.work(on: disk, after: events) == (0, 1))

        let head = try #require(try await engine.head(of: GrownStore.notes))
        let root = try await engine.space.headsRoot(engine.current.state.heads)
        let levels = [
            try await StoredTree<EntryRow>(root: head.entries).levelCounts(in: engine.space).count,
            try await engine.history(of: GrownStore.notes).levelCounts(in: engine.space).count,
            try await root.collections.levelCounts(in: engine.space).count,
            try await StoredTree<CollectionHistoryRow>(root: engine.current.histories)
                .levelCounts(in: engine.space).count,
        ]
        #expect(levels == cost.levelCounts)

        events = disk.events.count
        let document = SampleDocument(title: "changed")
        let name = GrownStore.entry(cost.rowCounts[0] / 2)
        let committed = try await engine.commit(document, as: name, of: GrownStore.notes)
        #expect(Self.work(on: disk, after: events) == (cost.writeCount, 2))

        let opened = try await disk.openEngine()
        #expect(try await opened.head(of: GrownStore.notes) == committed)
        let link = try #require(try await StoredTree<EntryRow>(root: committed.entries).row(name, in: opened.space))
        #expect(try await opened.document(of: link.value) == document)
    }

    /// Four zones in four parts of 1 TiB: their maps, four above them and the one above all.
    @Test func changesInFourZonesWriteNineMaps() async throws {
        let disk = SimulatedDisk(blockCount: 1 << 28)
        let layout = try #require(StoreLayout(blockCount: disk.blockCount))
        let medium = SimulatedMedium(disk: disk)
        var blocks = BlockMap(layout: layout, current: .initial, previous: .initial)

        for zone in [2, 101, 201, 301] {
            let first = zone * StoreLayout.zoneBlockCount
            try await blocks.take(first..<first + 1, on: medium)
        }

        #expect(blocks.changedZoneCount == 4)
        let top = try await blocks.write(to: medium)
        #expect(disk.events.count == 2 * 9)

        var found = BlockMap(layout: layout, current: top, previous: .initial)
        #expect(found.freeBlockCount == layout.pool.count - 4)

        for zone in [2, 101, 201, 301] {
            let first = zone * StoreLayout.zoneBlockCount
            #expect(try await found.isTaken(first, on: medium) == true)
            #expect(try await found.isTaken(first + 1, on: medium) == false)
        }
    }

    /// A map that left memory and is read again still knows both versions that are not to be written over.
    @Test func mapsReadAgainLeaveBothVersionsAlone() async throws {
        let disk = SimulatedDisk(blockCount: 1 << 24)
        let layout = try #require(StoreLayout(blockCount: disk.blockCount))
        let medium = SimulatedMedium(disk: disk)
        var blocks = BlockMap(layout: layout, current: .initial, previous: .initial)
        var written: Set<Int> = []

        for round in 0..<3 {
            // More zones than stay in memory, so that every map is read again in the next round.
            for zone in 2..<22 {
                _ = try await blocks.takeBlock(for: .primary, on: medium)
                let block = zone * StoreLayout.zoneBlockCount + round
                try await blocks.take(block..<block + 1, on: medium)
            }

            let events = disk.events.count
            blocks.settle(try await blocks.write(to: medium))

            for case .write(let block, _) in disk.events[events...] {
                #expect(written.insert(block).inserted, "block \(block) in round \(round)")
            }
        }
    }

    /// The smallest store, one whose last zone is one block, and the largest one the format can name.
    @Test(arguments: [256, 32_256, 32_257, 2 * 32_256 + 9, 1 << 24, 1 << 28, 1 << 30, 1 << 48])
    func aStoreOfAnySizeIsMadeAndWorks(blockCount: Int) async throws {
        let disk = SimulatedDisk.marked(blockCount: blockCount)
        var engine = try await disk.openEngine()

        for title in ["a", "b"] {
            _ = try await engine.commit(SampleDocument(title: title), as: "x", of: "notes")
        }

        let opened = try await disk.openEngine(provision: .existing)
        #expect(opened.current == engine.current)
        let older = try await opened.revision(1, of: "notes")
        #expect(try await opened.documents(in: older?.entries) == ["x": SampleDocument(title: "a")])

        let layout = try #require(StoreLayout(blockCount: blockCount))
        let heads = engine.current.state.heads.places
        let distance = try #require(heads.mirror).block - heads.primary.block
        #expect(layout.zoneCount < 3 || distance > blockCount / 3, "the copies lie far apart")
    }

    /// Every block of the pool is handed out, the first and the last too, and none twice.
    @Test(arguments: [768, 32_257, 2 * 32_256 + 100])
    func everyBlockOfThePoolIsTakenOnce(blockCount: Int) async throws {
        let layout = try #require(StoreLayout(blockCount: blockCount))
        let medium = SimulatedMedium(disk: SimulatedDisk(blockCount: blockCount))
        var blocks = BlockMap(layout: layout, current: .initial, previous: .initial)
        var random = SeededGenerator(seed: 3)
        var taken: Set<Int> = []
        var most = StoreGeometry.maximumObjectBlockCount

        while blocks.freeBlockCount > 0 {
            let count = Int.random(in: 1...most, using: &random)

            do throws(StoreFailure) {
                for run in try await blocks.takeRuns(of: count, leaving: 0, on: medium) {
                    for block in run {
                        #expect(taken.insert(block).inserted, "block \(block)")
                    }
                }
            } catch {
                // So many are not free in one zone, or not with two more for the list of their pieces.
                let free = layout.pool.count - taken.count
                #expect([.full(needing: free + count), .full(needing: count + 2)].contains(error))
                most = count - 1
            }
        }

        #expect(taken.count == layout.pool.count)
        #expect(taken.min() == layout.pool.lowerBound && taken.max() == layout.pool.upperBound - 1)
        await #expect(throws: StoreFailure.full(needing: 1)) { try await blocks.takeBlock(for: .primary, on: medium) }
    }
}
