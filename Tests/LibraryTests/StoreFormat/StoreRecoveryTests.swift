import Testing

@testable import StoreFormat

/// What is left of a store when its power goes, or its disk refuses, at any moment.
struct StoreRecoveryTests {
    /// The collection the tests commit to.
    private static var notes: StoreName { "notes" }

    /// Blocks enough for the run and a commit after it.
    private static let blockCount = 40

    /// How many commits the run makes.
    private static let commitCount = 4

    /// The document commit `revision` stores: small ones, and one of three blocks.
    private static func document(_ revision: UInt64) -> SampleDocument {
        SampleDocument(
            title: "revision \(revision)", changeCount: Int64(revision),
            body: revision == 3 ? [UInt8](repeating: 3, count: 9000) : [])
    }

    /// Commits the next revision of the notes to `log`: its document, and the ones before it.
    private static func commitNext(
        to log: inout StoreLog<SimulatedMedium>
    ) async throws(StoreFailure) -> StoreCollection {
        let current = try await log.collection(notes)
        let revision = (current?.revision ?? 0) + 1
        var entries = current?.entries ?? Directory()
        entries[StoreName(stringLiteral: "document \(revision)")] = try await log.append(document(revision))
        return try await log.commit(entries, to: notes)
    }

    /// Checks that `log` holds a revision of the notes, whole, and returns which: 0 for none.
    private static func checkedRevision(of log: borrowing StoreLog<SimulatedMedium>) async throws -> UInt64 {
        guard let collection = try await log.collection(notes) else {
            return 0
        }

        #expect(collection.entries.entries.count == Int(collection.revision))

        for revision in 1...collection.revision {
            let digest = try #require(collection.entries[StoreName(stringLiteral: "document \(revision)")])
            #expect(try await log.value(of: digest, as: SampleDocument.self) == document(revision))
        }

        return collection.revision
    }

    /// A blank disk that was formatted and took ``commitCount`` commits, each noted when it was
    /// answered.
    private static func run() async throws -> SimulatedDisk {
        let disk = SimulatedDisk(blockCount: blockCount)
        var log = try await disk.openStore()

        for _ in 0..<commitCount {
            _ = try await commitNext(to: &log)
            disk.noteAnsweredCommit()
        }

        return disk
    }

    /// Opens the store `loss` leaves on the disk for every fate of its unflushed writes, commits to it
    /// and opens it again, and returns the revision each first open found.
    private static func revisions(after loss: PowerLoss) async throws -> [UInt64] {
        var revisions: [UInt64] = []

        for fates in loss.fates {
            let disk = SimulatedDisk(loss.disk(after: fates))
            var log = try await disk.openStore()
            let revision = try await checkedRevision(of: log)
            revisions.append(revision)

            // What the loss left past the tail does not get in the way of what comes next.
            #expect(try await commitNext(to: &log).revision == revision + 1)
            #expect(try await checkedRevision(of: try await disk.openStore()) == revision + 1)
        }

        return revisions
    }

    /// The power goes after every write and every flush of a format and four commits, with every
    /// choice of which unflushed blocks the disk kept.
    @Test func aLossOfPowerLeavesTheLastAnsweredCommitOrTheOneInProgress() async throws {
        let events = try await Self.run().events
        let blank = SimulatedDisk(blockCount: Self.blockCount).blocks
        let losses = (0...events.count).map { PowerLoss(after: events.prefix($0), on: blank) }

        let found = try await withThrowingTaskGroup(of: (answered: UInt64, revisions: [UInt64]).self) { group in
            for loss in losses {
                group.addTask {
                    (UInt64(loss.answeredCommitCount), try await Self.revisions(after: loss))
                }
            }

            return try await group.reduce(into: []) { $0.append($1) }
        }

        for (answered, revisions) in found {
            #expect(
                revisions.allSatisfy { $0 == answered || $0 == answered + 1 },
                "revisions \(Set(revisions)) after \(answered) answered commits")
        }

        #expect(found.contains { $0.revisions.contains($0.answered + 1) }, "some loss kept the commit in progress")
        #expect(found.contains { $0.revisions.contains($0.answered) && $0.revisions.contains($0.answered + 1) })
    }

    /// The store's owner ends, not the power: the next one finds in the disk's cache what was never
    /// flushed, and what it shows must outlive a loss of power right after.
    @Test func whatAnOpenStoreShowsSurvivesALossOfPower() async throws {
        let events = try await Self.run().events
        let blank = SimulatedDisk(blockCount: Self.blockCount).blocks

        for count in 0...events.count {
            let loss = PowerLoss(after: events.prefix(count), on: blank)
            let cached = SimulatedDisk(loss.disk(after: Array(repeating: .kept, count: loss.unflushed.count)))
            let shown = try await Self.checkedRevision(of: try await cached.openStore())

            let later = PowerLoss(after: Array(events.prefix(count)) + cached.events, on: blank)
            let survived = SimulatedDisk(later.disk(after: Array(repeating: .lost, count: later.unflushed.count)))
            #expect(
                try await Self.checkedRevision(of: try await survived.openStore()) == shown, "after \(count) events")
        }
    }

    /// The disk refuses one request, whichever it is, and does the others.
    @Test func aRefusedRequestLosesNoAnsweredCommitAndEndsTheLogOnlyWhilePublishing() async throws {
        let requestCount = try await Self.run().requestCount
        var endedCount = 0

        for refused in 0..<requestCount {
            let disk = SimulatedDisk(blockCount: Self.blockCount, manner: .refuses(request: refused))
            var answered: UInt64 = 0
            var hasEnded = false

            do throws(StoreFailure) {
                var log = try await disk.openStore()

                while answered < Self.commitCount {
                    do throws(StoreFailure) {
                        answered = try await Self.commitNext(to: &log).revision
                    } catch .medium {
                        // Only the one request is refused: a log that did not end goes on as before.
                        hasEnded = log.hasEnded
                    }
                }
            } catch {
                #expect(error == (hasEnded ? .ended : .medium), "request \(refused)")
            }

            endedCount += hasEnded ? 1 : 0
            #expect(hasEnded == (answered < Self.commitCount) || answered == 0, "request \(refused)")

            let revision = try await Self.checkedRevision(of: try await disk.openStore())
            #expect(revision == answered || revision == answered + 1, "request \(refused)")
        }

        #expect(endedCount == 3 * Self.commitCount, "the two flushes and the superblock of each commit")
    }

    /// The case the two superblocks exist for: the newest is broken, and the one before it stands.
    @Test func aBrokenNewestSuperblockLeavesTheOneBefore() async throws {
        let disk = try await Self.run()
        let newest = Int(try await disk.openStore().generation % 2)
        var blocks = disk.blocks
        blocks[newest] = Array(blocks[newest][..<40] + SimulatedDisk.blankBlock[40...])

        let revision = try await Self.checkedRevision(of: try await SimulatedDisk(blocks).openStore())
        #expect(revision == UInt64(Self.commitCount - 1))
    }
}
