import Testing

@testable import StoreFormat

/// What clients do between the steps of a cycle, at each of them.
struct ReclaimInterleavingTests {
    /// What comes between two steps.
    enum Call: CaseIterable {
        /// A session opens on a revision that the cycle may be about to let go.
        case open

        /// A transaction goes back to such a revision and commits it.
        case restore

        /// An object is stored that links to one stored before the cycle began, which no revision has, and
        /// is committed.
        case commit

        /// The same, and the session ends at once: only the new revision leads to the older object.
        case commitAndEnd

        /// An object is stored for nobody.
        case drop

        /// The same is published again.
        case checkpoint

        /// The session ends.
        case end
    }

    /// The collection.
    private static var notes: StoreName { "notes" }

    /// The limits a cycle runs under, of which the second have it use the disk for its marks in a store of
    /// more than one zone.
    private static let limits = [ReclaimLimits(), StoreEngine<SimulatedMedium>.smallLimits]

    /// A store with twenty-five revisions.
    private static func filledBlocks() async throws -> SimulatedBlocks {
        let disk = SimulatedDisk.marked(blockCount: 768)
        var engine = try await disk.openEngine()

        for number in 1...25 {
            _ = try await engine.commit(SampleDocument(title: "\(number)"), as: "entry", of: notes)
        }

        return disk.blocks
    }

    /// Runs a cycle in the store in `blocks` with an open session, with `call` after `count` of its steps, and
    /// returns whether the cycle had more.
    private static func run(
        _ call: Call,
        after count: Int,
        _ limits: ReclaimLimits,
        in blocks: SimulatedBlocks
    ) async throws -> Bool {
        let disk = SimulatedDisk(blocks)
        var engine = try await disk.openEngine()
        let holder = engine.makePinHolder()
        let stored = try await engine.put(SampleDocument(title: "stored"))
        engine.pin(stored, for: holder)
        engine.startReclaiming(limits)

        for _ in 0..<count {
            guard try await engine.reclaim() == nil else {
                return false
            }
        }

        let expected = try await perform(call, with: stored, for: holder, in: &engine)
        try await engine.checkNothingReachedIsFree(on: disk, "after \(call) at step \(count)")

        while engine.isReclaiming {
            let publicationCount = engine.publicationCount
            _ = try await engine.reclaim()

            if engine.publicationCount != publicationCount {
                try await engine.checkNothingReachedIsFree(on: disk, "after \(call) at step \(count)")
            }
        }

        // What a session let go of during the walk stayed for the walk alone.
        let hasSessionEnded = call == .end || call == .commitAndEnd
        #expect(engine.pinnedLinks.isEmpty == hasSessionEnded, "after \(call) at step \(count)")

        // Whatever was freed is taken again, so what should not have been is written over.
        for number in 0..<20 {
            _ = try await engine.commit(SampleDocument(title: "over \(number)"), as: "other", of: "others")
        }

        try await engine.checkEverythingReachedIsWhole()

        if let expected {
            #expect(try await engine.documents(in: expected.entries) == expected.documents)
        }

        // Of the revisions there were, those stay that the rule keeps. None that was committed since goes.
        let newest = try #require(try await engine.head(of: notes)).revision
        let kept = try await engine.history(of: notes).allRows(in: engine.space).map { $0.key }
        let committed = newest > 25 ? [25] : [] as [UInt64]
        #expect(kept == AgeRule(head: 25).reversed() + committed, "after \(call) at step \(count)")

        engine.release(holder)
        try await engine.reclaimAll()
        #expect(engine.pinnedLinks.isEmpty)
        try await engine.checkNothingElseIsTaken(on: disk, "after \(call) at step \(count) and another cycle")
        return true
    }

    /// Makes `call`, and returns entries that must hold what they do now ever after; nil when it leaves
    /// none.
    private static func perform(
        _ call: Call,
        with stored: StoredLink,
        for holder: PinHolder,
        in engine: inout StoreEngine<SimulatedMedium>
    ) async throws -> (entries: StoredLink?, documents: [StoreName: SampleDocument])? {
        switch call {
        case .open, .restore:
            // The oldest there is: the rule lets it go, unless the cycle did already.
            var revision = try #require(try await engine.head(of: notes)).revision

            while let older = try await engine.revision(before: revision, of: notes) {
                revision = older
            }

            let opened = try await engine.revision(revision, of: notes)
            let entries = try #require(opened?.entries)
            engine.pin(entries, for: holder)

            if call == .restore {
                _ = try await engine.commit([], onto: entries, of: notes)
            }

            return (entries, ["entry": SampleDocument(title: "\(revision)")])
        case .commit, .commitAndEnd:
            var document = SampleDocument(title: "new")
            document.origin = ObjectID(stored.digest)
            let link = try await engine.put(document, knowing: [stored])
            engine.pin(link, for: holder)
            let committed = try await engine.commit([.put(EntryRow(name: "entry", value: link))], onto: nil, of: notes)

            if call == .commitAndEnd {
                engine.release(holder)
            }

            return (committed.entries, ["entry": document])
        case .drop:
            _ = try await engine.put(SampleDocument(title: "for nobody"))
        case .checkpoint:
            try await engine.checkpoint()
        case .end:
            engine.release(holder)
        }

        return nil
    }

    @Test(arguments: Call.allCases, [0, 1])
    func aCallBetweenAnyTwoStepsLosesNothing(call: Call, limits: Int) async throws {
        let blocks = try await Self.filledBlocks()
        var count = 0

        while try await Self.run(call, after: count, Self.limits[limits], in: blocks) {
            count += 1
        }

        #expect(count > 60, "a cycle takes \(count) steps")
    }

    /// Any order of calls, in a store of one zone and in one of three whose marks go to the disk.
    @Test(arguments: [768, 70_000])
    func noOrderOfCallsFreesWhatIsReached(blockCount: Int) async throws {
        var cycleCount = 0

        for seed in 0..<(blockCount > 768 ? 4 : 16) as Range<UInt64> {
            var trace = try await ReclaimTrace(
                blockCount: blockCount, seed: seed,
                limits: blockCount > 768 || seed % 2 == 1 ? Self.limits[1] : Self.limits[0])

            for step in 0..<300 {
                try await trace.goOn()

                if step % 50 == 49 {
                    try await trace.engine.checkEverythingReachedIsWhole()
                    try await trace.checkSessions()
                }
            }

            cycleCount += trace.cycleCount
            try await trace.finish(holdsOn: seed % 3 == 0)
        }

        #expect(cycleCount > 8, "\(cycleCount) cycles")
    }
}
