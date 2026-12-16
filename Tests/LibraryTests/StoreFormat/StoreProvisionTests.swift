import Testing

@testable import StoreFormat

/// Which extents a store is made in, which are opened, and which are left as they are.
struct StoreProvisionTests {
    /// The blocks of the demonstration's store.
    private static let blockCount = 768

    /// A disk with a store of two commits.
    private static func usedDisk() async throws -> SimulatedDisk {
        let disk = SimulatedDisk.marked(blockCount: blockCount)
        var engine = try await disk.openEngine()

        for title in ["a", "b"] {
            _ = try await engine.commit(SampleDocument(title: title), as: "x", of: "notes")
        }

        return disk
    }

    /// Opens `blocks` both ways a grant may say, requires `failure` each time, and that nothing was
    /// written.
    private static func requireRefusal(of blocks: SimulatedBlocks, _ failure: StoreFailure) async {
        for provision in [StoreProvision.existing, .fresh(firstBlock: SimulatedDisk.firstBlock)] {
            let disk = SimulatedDisk(blocks)
            await #expect(throws: failure) { try await disk.openEngine(provision: provision).current }
            #expect(disk.blocks == blocks)
        }
    }

    @Test func onlyAnExtentWithItsOwnMarkIsFormattedAndOnlyWhenItsGrantSaysSo() async throws {
        await Self.requireRefusal(of: SimulatedBlocks(count: Self.blockCount), .notProvisioned)

        let marked = SimulatedDisk.marked(blockCount: Self.blockCount)
        let blocks = marked.blocks

        for provision in [StoreProvision.existing, .fresh(firstBlock: 0)] {
            await #expect(throws: StoreFailure.notProvisioned) {
                try await marked.openEngine(provision: provision).current
            }
        }

        #expect(marked.blocks == blocks)

        var damaged = blocks
        damaged[FreshMark.block][3000] = 1
        await Self.requireRefusal(of: damaged, .notProvisioned)
        await Self.requireRefusal(of: marked.blocks.cut(to: 700), .notProvisioned)
        await Self.requireRefusal(of: SimulatedBlocks(count: 255), .tooSmall)
    }

    /// A store of the first version holds data, whatever lies beside it.
    @Test func aStoreOfAnotherVersionIsLeftAlone() async throws {
        // The first version kept its newest superblock in block 0 or 1, by its generation.
        for block in 0...1 {
            var blocks = SimulatedBlocks(count: Self.blockCount)
            blocks[block] = SimulatedDisk.superblock(ofVersion: 1)
            await Self.requireRefusal(of: blocks, .unsupportedFormat)
        }

        var both = SimulatedDisk.marked(blockCount: Self.blockCount).blocks
        both[1] = SimulatedDisk.superblock(ofVersion: 1)
        await Self.requireRefusal(of: both, .unsupportedFormat)
    }

    @Test func aStoreOpensOnlyInAnExtentOfItsSize() async throws {
        let whole = try await Self.usedDisk().blocks
        await Self.requireRefusal(of: whole.cut(to: 700), .otherExtent(blockCount: 768))
        await Self.requireRefusal(of: whole.cut(to: 800), .otherExtent(blockCount: 768))
    }

    /// What no loss of power leaves is damage, and not a reason to show an older state or to start over.
    @Test func damageIsNeverTakenForAnOlderStoreOrAFreshOne() async throws {
        let disk = try await Self.usedDisk()
        let whole = disk.blocks
        let layout = try #require(StoreLayout(blockCount: Self.blockCount))
        let pair = try await StoreAudit.pair(on: disk)
        #expect(pair.map { $0.generation } == [3, 2])

        // Both copies of the publication before the current one.
        var blocks = whole
        let before = layout.publicationBlocks(slot: pair[1].slot)
        blocks[before.primary] = SimulatedBlocks.blank
        blocks[before.mirror] = SimulatedBlocks.blank
        await Self.requireRefusal(of: blocks, .damaged(block: before.primary))

        // A whole publication of the right generation there, of another store.
        let stranger = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await stranger.openEngine()
        _ = try await engine.commit(SampleDocument(title: "other"), as: "x", of: "notes")
        blocks = whole
        blocks[before.primary] = stranger.blocks[before.primary]
        blocks[before.mirror] = stranger.blocks[before.mirror]
        await Self.requireRefusal(of: blocks, .damaged(block: before.primary))

        // The mark of a new extent where a later publication belongs.
        blocks = whole
        blocks[FreshMark.block] = SimulatedDisk.marked(blockCount: Self.blockCount).blocks[FreshMark.block]
        await Self.requireRefusal(of: blocks, .damaged(block: FreshMark.block))

        // Two whole copies of one generation that differ.
        let other = Publication(
            generation: 3, blockCount: 768, freeBlockCount: 1, sweptFreeBlockCount: 1, map: pair[0].map,
            predecessor: pair[0].predecessor, state: pair[0].state, previousState: pair[0].previousState,
            histories: pair[0].histories)
        blocks = whole
        blocks[layout.publicationBlocks(slot: 0).mirror] = SimulatedDisk.block { other.store(into: &$0) }
        await Self.requireRefusal(of: blocks, .damaged(block: 0))

        // Both copies of a root: the state before is still there, and is not shown in its place.
        blocks = whole
        let heads = pair[0].state.heads.places

        for copy in heads.copies {
            blocks[copy.block][200] ^= 1
        }

        let damaged = SimulatedDisk(blocks)
        await #expect(throws: StoreFailure.damaged(block: heads.primary.block)) {
            try await damaged.openEngine().current
        }
        #expect(damaged.blocks == blocks)
    }

    /// A loss of power as the mark was cleared leaves some of it beside the first publication. No later one
    /// comes before it is gone: beside the second it is damage.
    @Test func aMarkThatWasNotClearedGoesWithTheFirstOpening() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        let mark = disk.blocks[FreshMark.block]
        _ = try await disk.openEngine().current
        let new = disk.blocks

        var torn = mark
        torn.replaceSubrange(0..<512, with: SimulatedBlocks.blank[0..<512])
        torn[4000] = 1

        for rest in [mark, torn] {
            var blocks = new
            blocks[FreshMark.block] = rest
            let interrupted = SimulatedDisk(blocks)
            #expect(try await interrupted.openEngine(provision: .existing).current.generation == 1)
            #expect(interrupted.blocks == new)
        }

        var engine = try await disk.openEngine()
        _ = try await engine.commit(SampleDocument(title: "a"), as: "x", of: "notes")
        var blocks = disk.blocks
        blocks[FreshMark.block] = mark
        await Self.requireRefusal(of: blocks, .damaged(block: FreshMark.block))
    }

    /// A valid twin alone selects a publication, but does not prove that the repair was kept.
    @Test func openingChecksBothCopiesAfterRepair() async throws {
        let disk = try await Self.usedDisk()
        let layout = try #require(StoreLayout(blockCount: Self.blockCount))

        for publication in try await StoreAudit.pair(on: disk) {
            let pair = layout.publicationBlocks(slot: publication.slot)
            var blocks = disk.blocks
            blocks[pair.mirror] = SimulatedBlocks.blank
            let forgetful = SimulatedDisk(blocks, manner: .keepsOnly(block: pair.primary))

            await #expect(throws: StoreFailure.notKept) { try await forgetful.openEngine().publicationCount }
            forgetful.setManner(.faithful)
            _ = try await forgetful.openEngine()
            #expect(forgetful.blocks == disk.blocks)
        }
    }

    /// A refused open must leave the evidence of the failure intact, even with a superblock to repair.
    @Test func aLostRootStopsOpeningBeforeAnyRepair() async throws {
        let disk = try await Self.usedDisk()
        let layout = try #require(StoreLayout(blockCount: Self.blockCount))
        let current = try #require(try await StoreAudit.pair(on: disk).first)
        var blocks = disk.blocks
        blocks[layout.publicationBlocks(slot: current.slot).mirror] = SimulatedBlocks.blank

        for copy in current.state.heads.places.copies {
            blocks[copy.block] = SimulatedBlocks.blank
        }

        let broken = SimulatedDisk(blocks)
        await #expect(throws: StoreFailure.damaged(block: current.state.heads.places.primary.block)) {
            try await broken.openEngine().publicationCount
        }
        #expect(broken.writeCount == 0)
    }

    /// Power went after publication but before verification. Both the root and its map must read back.
    @Test func anInterruptedFormatKeepsItsMarkUntilTheRootAndMapAreChecked() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        let mark = disk.blocks[FreshMark.block]
        let publication = try await disk.openEngine().current
        let layout = try #require(StoreLayout(blockCount: Self.blockCount))
        let map = layout.mapBlocks(layout.topMap, slot: try #require(publication.map.slot))
        let heads = publication.state.heads.places
        let root = BlockPair(primary: heads.primary.block, mirror: try #require(heads.mirror).block)

        for pair in [root, map] {
            var blocks = disk.blocks
            blocks[FreshMark.block] = mark
            blocks[pair.primary] = SimulatedBlocks.blank
            blocks[pair.mirror] = SimulatedBlocks.blank
            let interrupted = SimulatedDisk(blocks)

            await #expect(throws: StoreFailure.damaged(block: pair.primary)) {
                try await interrupted.openEngine().publicationCount
            }
            #expect(interrupted.writeCount == 0)
        }
    }

    /// The disk behind a null device answers every write, and keeps the mark it never had to be given.
    @Test func aDiskThatForgetsTheFormatIsRefused() async throws {
        let mark = SimulatedDisk.marked(blockCount: Self.blockCount).blocks[FreshMark.block]
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount, manner: .keepsOnly(block: FreshMark.block))
        await #expect(throws: StoreFailure.notKept) { try await disk.openEngine().current }
        #expect(disk.blocks[FreshMark.block] == mark, "the mark is there until a store is")
    }
}
