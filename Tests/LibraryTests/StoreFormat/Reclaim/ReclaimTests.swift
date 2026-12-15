import Testing

@testable import StoreFormat

/// Making room: what goes, what stays, and when a cycle begins.
struct ReclaimTests {
    /// A collection that keeps its older revisions.
    private static var notes: StoreName { "notes" }

    /// The blocks of the demonstration's store.
    private static let blockCount = 768

    /// Commits `count` documents of `byteCount` bytes as one entry of `name`, one after another.
    private static func commit(
        _ count: Int,
        of byteCount: Int = 0,
        as entry: StoreName = "entry",
        to name: StoreName = notes,
        in engine: inout StoreEngine<SimulatedMedium>
    ) async throws {
        for _ in 0..<count {
            let revision = (try await engine.head(of: name)?.revision ?? 0) + 1
            let body = [UInt8](repeating: UInt8(truncatingIfNeeded: revision), count: byteCount)
            let document = SampleDocument(title: "\(name.text) \(revision)", body: body)
            _ = try await engine.commit(document, as: entry, of: name)
        }
    }

    @Test func aQuietCycleFreesExactlyWhatNothingLeadsTo() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        try await Self.commit(30, of: 5_000, in: &engine)
        _ = try await engine.put(SampleDocument(title: "in no revision"))
        let before = try await engine.allDocuments(of: Self.notes)

        let outcome = try await engine.reclaimAll()
        try await engine.checkNothingElseIsTaken(on: disk, "after a cycle")
        #expect(outcome.freedBlockCount > 100 && outcome.hasPrunedAll)
        #expect(outcome.droppedRevisionCount == 29 - AgeRule(head: 30).reduce(0) { count, _ in count + 1 })

        // Opened again, it has the same free blocks, and every revision that stayed.
        let reopened = try await disk.openEngine()
        #expect(reopened.space.blocks.freeBlockCount == engine.space.blocks.freeBlockCount)
        let after = try await reopened.allDocuments(of: Self.notes)
        #expect(Set(after.keys) == Set(AgeRule(head: 30)).union([30]))
        #expect(after.allSatisfy { before[$0.key] == $0.value })

        // Nothing is left for another to free but what publishing it took the place of.
        #expect(try await engine.reclaimAll() == ReclaimOutcome())
    }

    /// Hundreds of commits go on in a store that holds a few dozen without room being made.
    @Test func aSmallStoreTakesCommitsForEver() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        var cycleCount = 0

        for _ in 0..<600 {
            try await Self.commit(1, of: 9_000, in: &engine)

            if engine.needsReclaiming {
                try await engine.reclaimAll()
                cycleCount += 1
                #expect(engine.needsReclaiming == false)
            }
        }

        #expect(cycleCount > 5 && cycleCount < 60, "\(cycleCount) cycles")
        try await engine.checkEverythingReachedIsWhole()
        #expect(try await engine.head(of: Self.notes)?.revision == 600)
    }

    @Test func aRevisionSomebodyHasOpenStaysUntilTheyLetGo() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        try await Self.commit(1, of: 9_000, in: &engine)
        let first = try #require(try await engine.revision(1, of: Self.notes))
        let holder = engine.makePinHolder()
        let entries = try #require(first.entries)
        engine.pin(entries, for: holder)
        let stored = try await engine.put(SampleDocument(title: "stored and not committed"))
        engine.pin(stored, for: holder)

        try await Self.commit(40, in: &engine)
        try await engine.reclaimAll()
        await #expect(throws: StoreFailure.noSuchRevision) { try await engine.revision(1, of: Self.notes) }
        #expect(try await engine.documents(in: entries)["entry"]?.body.count == 9_000)
        #expect(try await engine.document(of: stored).title == "stored and not committed")
        try await engine.checkNothingElseIsTaken(on: disk, "with a session open")

        engine.release(holder)
        #expect(try await engine.reclaimAll().freedBlockCount >= entries.blockCount)
        try await engine.checkNothingElseIsTaken(on: disk, "with no session open")
    }

    /// What the last commit removed is the state to fall back on until another commit, whatever is
    /// published in between.
    @Test func theStateBeforeTheLastCommitOutlivesEveryCycle() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        let alone: StoreName = "alone"
        _ = try await engine.commit(
            SampleDocument(title: "large", body: [UInt8](repeating: 1, count: 60_000)), as: "entry", of: alone,
            keepsHistory: false)
        let entries = try await engine.head(of: alone)?.entries
        _ = try await engine.commit([.remove("entry")], onto: entries, of: alone, keepsHistory: false)

        for _ in 0..<5 {
            try await engine.reclaimAll()
            try await engine.checkpoint()
        }

        let before = try #require(engine.current.previousState)
        let head = try #require(try await engine.head(of: alone, in: before))
        #expect(try await engine.documents(in: head.entries)["entry"]?.body.count == 60_000)

        let free = engine.space.blocks.freeBlockCount
        _ = try await engine.commit(SampleDocument(title: "small"), as: "other", of: alone, keepsHistory: false)
        try await engine.reclaimAll()
        #expect(engine.space.blocks.freeBlockCount > free + 10)
    }

    @Test func aCycleBeginsWhenLittleRoomIsLeftAndNotAgainForNothing() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        #expect(engine.needsReclaiming == false)

        while !engine.needsReclaiming {
            try await Self.commit(1, of: 30_000, as: "large", in: &engine)
        }

        // An eighth of the pool, since the store had more than twice that when it was made.
        #expect(engine.ordinaryFreeBlockCount < engine.space.layout.pool.count / 8)

        // With every revision pinned a cycle leaves less than that, and the next one waits until half of what
        // it left is gone.
        let holder = engine.makePinHolder()
        var left = Int.max

        while left >= engine.space.layout.pool.count / 8 {
            for row in try await engine.history(of: Self.notes).allRows(in: engine.space) {
                engine.pin(try #require(row.entries), for: holder)
            }

            try await engine.reclaimAll()
            left = engine.ordinaryFreeBlockCount
            #expect(engine.needsReclaiming == false)

            while engine.ordinaryFreeBlockCount > 40 && left >= engine.space.layout.pool.count / 8 {
                try await Self.commit(1, of: 30_000, as: "large", in: &engine)
            }
        }

        while engine.needsReclaiming == false {
            _ = try await engine.put(SampleDocument(title: "more"))
        }

        #expect(engine.ordinaryFreeBlockCount == (left + 1) / 2 - 1)
    }

    @Test func oneCycleIsUnderWayAtATimeAndCanBeStopped() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        try await Self.commit(20, in: &engine)
        #expect(try await engine.reclaim() == nil)

        engine.startReclaiming()
        _ = try await engine.reclaim()
        let walkCount = engine.walkCount
        engine.startReclaiming()
        #expect(engine.isReclaiming && engine.walkCount == walkCount)

        let free = engine.space.blocks.freeBlockCount
        engine.stopReclaiming()
        #expect(engine.isReclaiming == false && engine.space.marks == nil)
        #expect(engine.space.blocks.freeBlockCount == free)
        try await engine.reclaimAll()
        try await engine.checkNothingElseIsTaken(on: disk, "after one that was stopped")
    }

    /// A hundred revisions of which a few stay go in one publication, not in sixty.
    @Test func manyRevisionsGoAtATime() async throws {
        let disk = SimulatedDisk.marked(blockCount: 6_000)
        var engine = try await disk.openEngine()
        try await Self.commit(300, in: &engine)
        let before = engine.publicationCount
        let outcome = try await engine.reclaimAll()
        #expect(outcome.droppedRevisionCount > 200)

        // The revisions, the same again before the walk, and what became free.
        #expect(engine.publicationCount - before == 3)
    }

    /// With no more room than one name's removal takes, the histories cannot be written without what is to
    /// go. Other blocks become free, and the next cycle goes on.
    @Test func aCycleThatCannotWriteAHistoryFreesWhatItCan() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        try await Self.commit(40, in: &engine)
        let left = engine.space.blocks.freeBlockCount - StoreLayout.emergencyReserve

        for _ in 0..<left {
            _ = try await engine.space.blocks.takeBlock(for: .primary, on: engine.space.medium)
        }

        let outcome = try await engine.reclaimAll()
        #expect(!outcome.hasPrunedAll && outcome.droppedRevisionCount == 0 && outcome.freedBlockCount > left)
        #expect(try await engine.revision(1, of: Self.notes) != nil)
        #expect(try await engine.reclaimAll().hasPrunedAll)
        try await engine.checkNothingElseIsTaken(on: disk, "after the second")
    }

    @Test func collectionsWithoutHistoryAndEmptyOnesTakeACycleToo() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await disk.openEngine()
        try await engine.reclaimAll()
        try await engine.checkNothingElseIsTaken(on: disk, "with nothing in it")

        for number in 0..<30 {
            _ = try await engine.commit(
                SampleDocument(title: "\(number)"), as: "entry", of: "alone", keepsHistory: false)
        }

        _ = try await engine.commit([], onto: nil, of: "empty")
        _ = try await engine.commit([], onto: nil, of: "empty")
        try await engine.reclaimAll()
        try await engine.checkNothingElseIsTaken(on: disk, "with no history")
        let empty = try #require(try await engine.revision(1, of: "empty"))
        #expect(empty.entries == nil)
    }
}
