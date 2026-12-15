import Testing

@testable import StoreFormat

/// What is left of a store when its power goes, or its disk refuses or lies, while room is made in it.
struct ReclaimRecoveryTests {
    /// A collection that keeps its older revisions.
    private static var notes: StoreName { "notes" }

    /// The blocks of the demonstration's store.
    private static let blockCount = 768

    /// A disk with a store of twenty-five revisions of the notes, whose last one has three entries, and some
    /// that nothing leads to.
    private static func filledDisk(blockCount: Int = blockCount) async throws -> SimulatedDisk {
        let disk = SimulatedDisk.marked(blockCount: blockCount)
        var engine = try await disk.openEngine()

        for number in 1...25 {
            let document = SampleDocument(title: "\(number)", body: [UInt8](repeating: 1, count: number % 3 * 4_000))
            let entry = StoreName(stringLiteral: "entry \(number % 3)")
            _ = try await engine.commit(document, as: entry, of: notes)
        }

        _ = try await engine.put(SampleDocument(title: "for nobody"))
        return disk
    }

    /// Opens what `loss` left on the disk after `fates`, checks that every revision in it is one that
    /// `written` has, whole, with at least `answered` as the newest, and that nothing it needs is free.
    /// Returns the store with the disk.
    private static func reopen(
        _ loss: PowerLoss,
        _ fates: [SimulatedDisk.Fate],
        written: [StoreName: [UInt64: [StoreName: SampleDocument]]],
        _ moment: String
    ) async throws -> SimulatedDisk {
        let disk = SimulatedDisk(loss.disk(after: fates))
        let engine = try await disk.openEngine()
        try await StoreEngine<SimulatedMedium>.checkNothingPublishedIsFree(on: disk, moment)
        try await engine.checkEverythingReachedIsWhole()
        var newestCount = 0

        for (name, revisions) in written {
            for (revision, documents) in try await engine.allDocuments(of: name) {
                #expect(documents == revisions[revision], "revision \(revision) of \(name.text), \(moment)")
            }

            newestCount += Int(try await engine.head(of: name)?.revision ?? 0)
        }

        #expect([0, 1].contains(newestCount - loss.answeredCommitCount), "\(moment)")
        return disk
    }

    /// Sessions and cycles go on as in the interleaving tests. The power goes at any moment. The store that is
    /// left makes room itself, and the power goes again while it does.
    @Test(arguments: 0..<12 as Range<UInt64>)
    func aLossOfPowerAtAnyMomentLeavesEveryRevisionWhole(seed: UInt64) async throws {
        let isLarge = seed % 4 == 3
        let count = isLarge ? 70_000 : Self.blockCount
        let small = StoreEngine<SimulatedMedium>.smallLimits
        var trace = try await ReclaimTrace(
            blockCount: count, seed: seed + 100, limits: isLarge ? small : ReclaimLimits())

        for _ in 0..<250 {
            try await trace.goOn()
        }

        let events = trace.disk.events
        let blank = SimulatedDisk.marked(blockCount: count).blocks
        var random = SeededGenerator(seed: seed)

        for _ in 0..<12 {
            let eventCount = Int.random(in: events.count / 4...events.count, using: &random)
            let loss = PowerLoss(after: events.prefix(eventCount), on: blank)

            for fates in loss.fates(count: 1, using: &random).shuffled(using: &random).prefix(2) {
                let moment = "seed \(seed), after \(eventCount)"
                let disk = try await Self.reopen(loss, fates, written: trace.written, moment)
                let before = disk.blocks
                var engine = try await disk.openEngine()
                try await engine.reclaimAll(small)
                try await engine.checkNothingElseIsTaken(on: disk, "\(moment), and a cycle")

                // The second life's cycle commits nothing, so as many commits are answered as before.
                let againCount = Int.random(in: 0...disk.events.count, using: &random)
                var again = PowerLoss(after: disk.events.prefix(againCount), on: before)
                again.answer(loss.answeredCommitCount)

                for fates in again.fates(count: 1, using: &random).shuffled(using: &random).prefix(1) {
                    _ = try await Self.reopen(
                        again, fates, written: trace.written, "\(moment), then after \(againCount) of a cycle")
                }
            }
        }
    }

    /// The disk refuses one request of a cycle and of the commit in the middle of it, each in turn. What was
    /// freed by then was not reached, and what opens the store again finds it whole.
    @Test(arguments: [blockCount, 70_000])
    func aRequestTheDiskRefusesFreesNothingThatIsReached(blockCount: Int) async throws {
        let blocks = try await Self.filledDisk(blockCount: blockCount).blocks
        let limits = blockCount > Self.blockCount ? StoreEngine<SimulatedMedium>.smallLimits : ReclaimLimits()
        var refused = 0
        var wasRefused = true
        var endedCount = 0
        var survivedCount = 0

        // Every request in a small store, and one in seven in a large one.
        while wasRefused {
            let disk = SimulatedDisk(blocks)
            var engine = try await disk.openEngine()
            let first = disk.requestCount
            disk.setManner(.refuses(request: first + refused))
            var hasCommitted = false
            var stepCount = 0
            engine.startReclaiming(limits)

            while engine.isReclaiming {
                _ = try? await engine.reclaim()
                stepCount += 1

                if stepCount == 70 {
                    let document = SampleDocument(title: "between")
                    hasCommitted = (try? await engine.commit(document, as: "between", of: Self.notes)) != nil
                }
            }

            wasRefused = disk.requestCount > first + refused
            disk.setManner(.faithful)

            if engine.hasEnded {
                endedCount += 1
            } else {
                survivedCount += 1
                try await engine.checkNothingReachedIsFree(on: disk, "request \(refused)")

                // The next cycle finds the store as any other does.
                try await engine.reclaimAll(limits)
                try await engine.checkNothingElseIsTaken(on: disk, "request \(refused), and another cycle")
            }

            let reopened = try await disk.openEngine()
            try await StoreEngine<SimulatedMedium>.checkNothingPublishedIsFree(on: disk, "request \(refused)")
            try await reopened.checkEverythingReachedIsWhole()
            let revision = try #require(try await reopened.head(of: Self.notes)).revision
            #expect(hasCommitted ? revision == 26 : revision == 25 || revision == 26)
            refused += blockCount > Self.blockCount ? 7 : 1
        }

        #expect(endedCount > 3 && survivedCount > 10, "\(endedCount) ended, \(survivedCount) went on")
    }

    /// A commit takes blocks while the walk is on, and their marks do not go to the disk: the commit stands,
    /// and the walk, which may have lost others with them, ends with nothing freed.
    @Test func aMarkThatIsLostEndsTheCycleAndNotTheCommit() async throws {
        let disk = try await Self.filledDisk(blockCount: 70_000)
        var engine = try await disk.openEngine()
        engine.startReclaiming(StoreEngine<SimulatedMedium>.smallLimits)

        while engine.cycle?.walk == nil {
            _ = try await engine.reclaim()
        }

        for _ in 0..<20 {
            _ = try await engine.reclaim()
        }

        let free = engine.space.blocks.freeBlockCount
        disk.setManner(.refusesToWrite(engine.space.layout.scratch))
        let committed = try await engine.commit(SampleDocument(title: "new"), as: "new", of: Self.notes)
        disk.setManner(.faithful)
        await #expect(throws: StoreFailure.medium) { try await engine.reclaim() }
        #expect(engine.isReclaiming == false && engine.space.blocks.freeBlockCount < free)
        #expect(committed.revision == 26)

        try await engine.reclaimAll(StoreEngine<SimulatedMedium>.smallLimits)
        try await engine.checkNothingElseIsTaken(on: disk, "after the next cycle")
        try await engine.checkEverythingReachedIsWhole()
    }

    /// The walk reads the second copy of a node whose first one is not whole, and gives up when neither is,
    /// with nothing freed.
    @Test func aNodeWithOneCopyLeftIsWalkedAndOneWithNoneEndsTheCycle() async throws {
        let filled = try await Self.filledDisk()
        let engine = try await filled.openEngine()
        let heads = engine.current.state.heads.places
        let history = try #require(try await engine.history(of: Self.notes).root).places
        let newest = try #require(try await engine.head(of: Self.notes)?.entries).places

        for places in [heads, history, newest] {
            let mirror = try #require(places.mirror).block

            for broken in [[places.primary.block], [mirror], [places.primary.block, mirror]] {
                let disk = SimulatedDisk(filled.blocks)
                var engine = try await disk.openEngine()

                for block in broken {
                    var bytes = try disk.read(block, count: 1)
                    bytes[100] ^= 1
                    try disk.write(bytes, at: block)
                }

                guard broken.count == 2 else {
                    try await engine.reclaimAll()
                    try await engine.checkNothingElseIsTaken(on: disk, "with \(broken) broken")
                    continue
                }

                let free = engine.space.blocks.freeBlockCount
                await #expect(throws: StoreFailure.damaged(block: places.primary.block)) {
                    try await engine.reclaimAll()
                }
                #expect(engine.space.blocks.freeBlockCount <= free && engine.isReclaiming == false)
            }
        }
    }

    /// Under a node whose first copy is gone lies a chain longer than the walk's queue. The node waits in the
    /// queue, since its second copy would not be found by its mark.
    @Test func aNodeWithOneCopyLeftIsNotForgottenForAChainUnderIt() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        var last = try await engine.put(SampleDocument(title: "0"))

        for number in 1..<100 {
            var document = SampleDocument(title: "\(number)")
            document.origin = ObjectID(last.digest)
            last = try await engine.put(document, knowing: [last])
        }

        let committed = try await engine.commit([.put(EntryRow(name: "entry", value: last))], onto: nil, of: Self.notes)
        let node = try #require(committed.entries).places.primary.block
        var bytes = try disk.read(node, count: 1)
        bytes[100] ^= 1
        try disk.write(bytes, at: node)
        try await engine.reclaimAll()
        try await engine.checkNothingElseIsTaken(on: disk, "with a chain under a node with one copy")
    }

    /// A value that others link through has one copy: no choice is made without it, and nothing freed.
    @Test func aBrokenValueWithLinksEndsTheCycle() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        let origin = try await engine.put(SampleDocument(title: "origin"))
        var document = SampleDocument(title: "follower")
        document.origin = ObjectID(origin.digest)
        let link = try await engine.put(document, knowing: [origin])
        _ = try await engine.commit([.put(EntryRow(name: "entry", value: link))], onto: nil, of: Self.notes)
        _ = try await engine.put(SampleDocument(title: "for nobody"))

        let block = link.places.primary.block
        let whole = try disk.read(block, count: 1)
        var bytes = whole
        bytes[200] ^= 1
        try disk.write(bytes, at: block)
        let free = engine.space.blocks.freeBlockCount
        await #expect(throws: StoreFailure.damaged(block: block)) { try await engine.reclaimAll() }
        #expect(engine.space.blocks.freeBlockCount == free)

        try disk.write(whole, at: block)
        try await engine.reclaimAll()
        try await engine.checkNothingElseIsTaken(on: disk, "once it is whole")
    }

    /// Something reached lies in a block the maps say is free: the cycle frees nothing in that zone.
    @Test func aFreeBlockThatIsReachedIsDamage() async throws {
        let disk = try await Self.filledDisk()
        var engine = try await disk.openEngine()
        engine.startReclaiming()

        while engine.cycle?.sweptZone == nil {
            _ = try await engine.reclaim()
        }

        let free = try #require((0..<Self.blockCount).last { engine.space.layout.pool.contains($0) })
        var block = free

        while try await engine.space.blocks.isTaken(block, on: engine.space.medium) {
            block -= 1
        }

        try await engine.space.marks?.set(.protected, for: block..<block + 1, on: engine.space.medium)
        let count = engine.space.blocks.freeBlockCount
        await #expect(throws: StoreFailure.self) { try await engine.reclaim() }
        #expect(engine.space.blocks.freeBlockCount == count && engine.hasEnded == false)
    }

    /// On a disk of a terabyte the zones where something was freed are published sixteen at a time, and the
    /// marks of those the walk did not come to are not read.
    @Test func aLargeStoreIsSweptSixteenZonesAtATime() async throws {
        let count = 268_435_456
        let disk = SimulatedDisk.marked(blockCount: count)
        var engine = try await disk.openEngine()
        _ = try await engine.commit(SampleDocument(title: "kept"), as: "entry", of: Self.notes)

        // One block in each of forty zones that nothing leads to.
        for zone in 100..<140 {
            let block = zone * StoreLayout.zoneBlockCount
            try await engine.space.blocks.take(block..<block + 1, on: engine.space.medium)
        }

        engine.startReclaiming()

        while engine.cycle?.sweptZone == nil {
            _ = try await engine.reclaim()
        }

        let before = engine.publicationCount
        let eventCount = disk.events.count

        while engine.isReclaiming {
            _ = try await engine.reclaim()
        }

        // Zones 96 to 111, 112 to 127 and 128 to 143, and then the count of free blocks.
        #expect(engine.publicationCount - before == 4)
        let flushes = disk.events[eventCount...].filter { if case .flush = $0 { true } else { false } }
        #expect(flushes.count == 2 * Int(engine.publicationCount - before))
        try await engine.checkNothingElseIsTaken(on: disk, "after a sweep")
    }
}
