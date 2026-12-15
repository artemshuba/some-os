import Testing

@testable import StoreFormat

/// What is left of a store of any size when its power goes, or its disk refuses, at any moment.
struct EngineRecoveryTests {
    /// The collection the tests commit to.
    private static var notes: StoreName { "notes" }

    /// The blocks of the demonstration's store.
    private static let blockCount = 768

    /// How many commits ``run(manner:)`` makes.
    private static let commitCount = 5

    /// Seeds whose runs meet three losses of power one after another.
    private static let seeds = 0..<24 as Range<UInt64>

    /// The document of revision `revision`: small ones, and one of three blocks.
    private static func document(_ revision: UInt64) -> SampleDocument {
        SampleDocument(
            title: "revision \(revision)", changeCount: Int64(revision),
            body: revision == 3 ? [UInt8](repeating: 3, count: 9000) : [])
    }

    /// The entry revision `revision` changes: each of three in turn.
    private static func entry(_ revision: UInt64) -> StoreName {
        StoreName(stringLiteral: "entry \(revision % 3)")
    }

    /// Commits the next revision of the notes.
    private static func commitNext(
        to engine: inout StoreEngine<SimulatedMedium>
    ) async throws(StoreFailure) -> UInt64 {
        let revision = (try await engine.head(of: notes)?.revision ?? 0) + 1
        return try await engine.commit(document(revision), as: entry(revision), of: notes).revision
    }

    /// Checks that `engine` holds a revision of the notes and every older one it still names, whole, and
    /// the state before the last commit, and returns which revision is the newest: 0 for none.
    private static func checkedRevision(of engine: borrowing StoreEngine<SimulatedMedium>) async throws -> UInt64 {
        let head = try await engine.head(of: notes)
        let newest = head?.revision ?? 0

        if let previous = engine.current.previousState {
            let before = try await engine.head(of: notes, in: previous)
            #expect((before?.revision ?? 0) + 1 == newest)
            try await check(before?.asHistory, in: engine)
        }

        for row in try await engine.history(of: notes).allRows(in: engine.space) {
            #expect(row.key < newest)
            try await check(row, in: engine)
        }

        try await check(head?.asHistory, in: engine)
        return newest
    }

    /// Checks that the entries of `revision` are the ones its commit left.
    private static func check(
        _ revision: HistoryRow?,
        in engine: borrowing StoreEngine<SimulatedMedium>
    ) async throws {
        guard let revision else {
            return
        }

        var expected: [StoreName: SampleDocument] = [:]

        for older in max(1, Int64(revision.key) - 2)...Int64(revision.key) {
            expected[entry(UInt64(older))] = document(UInt64(older))
        }

        #expect(try await engine.documents(in: revision.entries) == expected, "revision \(revision.key)")
    }

    /// A marked disk that was formatted and took ``commitCount`` commits, each noted when it was
    /// answered, some of its history removed and its maps published on the way.
    private static func run(manner: SimulatedDisk.Manner = .faithful) async throws -> SimulatedDisk {
        let disk = SimulatedDisk.marked(blockCount: blockCount, manner: manner)
        var engine = try await disk.openEngine()

        for commit in 0..<commitCount {
            _ = try await commitNext(to: &engine)
            disk.noteAnsweredCommit()

            if commit == 3 {
                try await engine.removeRevisions([1], of: notes)
                try await engine.checkpoint()
            }
        }

        return disk
    }

    /// The power goes after every write and every flush of a format, five commits and what makes room,
    /// with many choices of which blocks, or parts of them, the disk kept.
    @Test func aLossOfPowerLeavesTheLastAnsweredCommitOrTheOneInProgress() async throws {
        let events = try await Self.run().events
        let blank = SimulatedDisk.marked(blockCount: Self.blockCount).blocks

        let found = try await withThrowingTaskGroup(of: (answered: UInt64, revisions: Set<UInt64>).self) { group in
            for count in 0...events.count {
                group.addTask {
                    let loss = PowerLoss(after: events.prefix(count), on: blank)
                    var random = SeededGenerator(seed: UInt64(count))
                    var revisions: Set<UInt64> = []

                    for fates in loss.fates(count: 6, using: &random) {
                        let disk = SimulatedDisk(loss.disk(after: fates))
                        var engine = try await disk.openEngine()
                        let revision = try await Self.checkedRevision(of: engine)
                        revisions.insert(revision)

                        // What the loss left in free blocks does not get in the way of what comes next.
                        #expect(try await Self.commitNext(to: &engine) == revision + 1)
                        #expect(try await Self.checkedRevision(of: try await disk.openEngine()) == revision + 1)
                    }

                    return (UInt64(loss.answeredCommitCount), revisions)
                }
            }

            return try await group.reduce(into: []) { $0.append($1) }
        }

        for (answered, revisions) in found {
            #expect(
                revisions.isSubset(of: [answered, answered + 1]), "\(revisions) after \(answered) answered commits")
        }

        #expect(
            found.contains { $0.revisions == [$0.answered, $0.answered + 1] },
            "the commit in progress may go either way")
    }

    /// A store's power goes, and goes again while it recovers or works on, and again.
    @Test(arguments: Self.seeds)
    func oneLossOfPowerAfterAnotherLosesNoAnsweredCommit(seed: UInt64) async throws {
        var random = SeededGenerator(seed: seed)
        var blocks = SimulatedDisk.marked(blockCount: Self.blockCount).blocks
        var answered: UInt64 = 0

        for _ in 0..<3 {
            let disk = SimulatedDisk(blocks)
            var engine = try await disk.openEngine()
            let found = try await Self.checkedRevision(of: engine)
            #expect(found == answered || found == answered + 1)
            let openingCount = disk.events.count

            for _ in 0..<Int.random(in: 1...4, using: &random) {
                _ = try await Self.commitNext(to: &engine)
                disk.noteAnsweredCommit()
            }

            let events = disk.events
            let count = Int.random(in: 0...events.count, using: &random)
            let loss = PowerLoss(after: events.prefix(count), on: blocks)
            let choices = loss.fates(count: 4, using: &random)
            blocks = loss.disk(after: choices[Int.random(in: 0..<choices.count, using: &random)])

            // What an opened store showed is durable, so it counts as answered once it was opened.
            answered = count >= openingCount ? found + UInt64(loss.answeredCommitCount) : answered
        }

        let last = try await Self.checkedRevision(of: try await SimulatedDisk(blocks).openEngine())
        #expect(last == answered || last == answered + 1)
    }

    /// The store's owner ends, not the power: what the next one shows must outlive a loss of power right
    /// after, though nobody flushed it before.
    @Test func whatAnOpenStoreShowsSurvivesALossOfPower() async throws {
        let events = try await Self.run().events
        let blank = SimulatedDisk.marked(blockCount: Self.blockCount).blocks

        for count in 0...events.count {
            let loss = PowerLoss(after: events.prefix(count), on: blank)
            let cached = SimulatedDisk(loss.disk(after: Array(repeating: .kept, count: loss.unflushed.count)))
            let shown = try await Self.checkedRevision(of: try await cached.openEngine())

            let later = PowerLoss(after: Array(events.prefix(count)) + cached.events, on: blank)
            let survived = SimulatedDisk(later.disk(after: Array(repeating: .lost, count: later.unflushed.count)))
            #expect(
                try await Self.checkedRevision(of: try await survived.openEngine()) == shown, "after \(count) events")
        }
    }

    /// The disk refuses one request, whichever it is, and does the others.
    @Test func aRefusedRequestLosesNoAnsweredCommit() async throws {
        let requestCount = try await Self.run().requestCount

        for refused in 0..<requestCount {
            let disk = SimulatedDisk.marked(blockCount: Self.blockCount, manner: .refuses(request: refused))
            var answered: UInt64 = 0
            var hasEnded = false

            do throws(StoreFailure) {
                var engine = try await disk.openEngine()

                while answered < Self.commitCount {
                    do throws(StoreFailure) {
                        answered = try await Self.commitNext(to: &engine)
                    } catch .medium {
                        // Only the one request is refused: an engine that did not end goes on as before.
                        hasEnded = engine.hasEnded
                    }
                }
            } catch {
                #expect(error == (hasEnded ? .ended : .medium), "request \(refused)")
            }

            let revision = try await Self.checkedRevision(of: try await SimulatedDisk(disk.blocks).openEngine())
            #expect(revision == answered || hasEnded && revision == answered + 1, "request \(refused)")
        }
    }

    /// Once a publication failed half way, the engine takes nothing more: the medium may hold it, and
    /// another of the same generation would be a second truth.
    @Test func anEngineWhosePublicationFailedTakesNothingMore() async throws {
        let counted = SimulatedDisk.marked(blockCount: Self.blockCount)
        var first = try await counted.openEngine()
        _ = try await Self.commitNext(to: &first)

        // The last five requests of a commit: a flush, two superblocks, a flush, and before them a map.
        for refused in counted.requestCount - 5..<counted.requestCount {
            let disk = SimulatedDisk.marked(blockCount: Self.blockCount, manner: .refuses(request: refused))
            var engine = try await disk.openEngine()
            await #expect(throws: StoreFailure.medium) { try await Self.commitNext(to: &engine) }
            #expect(engine.hasEnded == true, "request \(refused)")

            let events = disk.events.count
            await #expect(throws: StoreFailure.ended) { try await engine.checkpoint() }
            await #expect(throws: StoreFailure.ended) { try await engine.put(SampleDocument(title: "a")) }
            await #expect(throws: StoreFailure.ended) { try await engine.removeRevisions([1], of: Self.notes) }
            await #expect(throws: StoreFailure.ended) {
                try await engine.commit([], onto: nil, of: Self.notes)
            }
            #expect(disk.events.count == events)
        }
    }

    /// Each copy of everything a store keeps twice may be lost for good.
    @Test func everyStructureIsReadFromItsOtherCopy() async throws {
        let disk = try await Self.run()
        let whole = disk.blocks
        let layout = try #require(StoreLayout(blockCount: Self.blockCount))
        let current = try #require(try await StoreAudit.pair(on: disk).first)
        let audit = try await StoreAudit(of: current, on: disk)
        var copies = [
            layout.publicationBlocks(slot: current.slot), layout.mapBlocks(layout.topMap, slot: current.map.slot ?? 0),
        ]

        for link in audit.mirroredLinks {
            copies.append(
                BlockPair(primary: link.primary.block, mirror: try #require(link.mirror).block))
        }

        #expect(copies.count > 8)

        for pair in copies {
            for block in [pair.primary, pair.mirror] {
                var blocks = whole
                blocks[block] = [UInt8](repeating: 0xa5, count: StoreGeometry.blockByteCount)
                let damaged = SimulatedDisk(blocks)
                var engine = try await damaged.openEngine()
                #expect(try await Self.checkedRevision(of: engine) == Self.commitCount, "without block \(block)")
                _ = try await Self.commitNext(to: &engine)
            }
        }
    }

    /// A publication that lost one copy gets it back when the store opens, before the next one could
    /// leave the store with none.
    @Test func aMissingCopyOfAPublicationIsWrittenAgain() async throws {
        let disk = try await Self.run()
        let whole = disk.blocks
        let layout = try #require(StoreLayout(blockCount: Self.blockCount))

        for publication in try await StoreAudit.pair(on: disk) {
            let pair = layout.publicationBlocks(slot: publication.slot)

            for block in [pair.primary, pair.mirror] {
                var blocks = whole
                blocks[block] = SimulatedBlocks.blank
                let damaged = SimulatedDisk(blocks)
                _ = try await damaged.openEngine()
                #expect(damaged.blocks == whole)
            }
        }
    }
}
