import Testing

@testable import StoreFormat

/// What is left of large values and their names when the power goes while they are written.
struct LargeValueRecoveryTests {
    /// What one revision holds: the bytes of each name.
    private typealias Files = [StoreName: [UInt8]]

    /// The collection.
    private static var files: StoreName { "files" }

    /// The blocks of the store.
    private static let blockCount = 768

    /// What each revision holds, from revision 0: a value of three pieces, the same changed in the middle, cut
    /// off and renamed over another, all by one commit each.
    private static var revisions: [Files] {
        let first = sampleBytes(2 * LargeValue.chunkByteCount + 100, seed: 1)
        var second = first
        second.replaceSubrange(65_400..<65_500, with: [UInt8](repeating: 9, count: 100))
        let other = sampleBytes(5_000, seed: 2)
        return [
            [:], ["draft": first, "final": other], ["draft": second, "final": other], ["final": second],
            ["final": Array(second.prefix(66_000))],
        ]
    }

    /// Commits ``revisions`` to a new store, each answer noted.
    private static func run() async throws -> SimulatedDisk {
        let disk = SimulatedDisk.marked(blockCount: blockCount)
        var engine = try await disk.openEngine()
        let files = revisions

        // Made from nothing.
        var edits = EntryEdits(limit: 2)

        for (name, bytes) in files[1].sorted(by: { $0.key < $1.key }) {
            let draft = try await engine.write(bytes, at: 0, to: LargeDraft(of: .empty))
            #expect(edits.set(name, to: .draft(draft)) == true)
        }

        var entries = try await engine.commit(edits, onto: nil, of: self.files).entries
        disk.noteAnsweredCommit()

        // Written over, across two pieces.
        let first = try #require(try await engine.largeValue(of: "draft", in: entries))
        let changed = try await engine.write(
            [UInt8](repeating: 9, count: 100), at: 65_400, to: LargeDraft(of: first))
        entries = try await engine.commit(changed, as: "draft", of: self.files).entries
        disk.noteAnsweredCommit()

        // Renamed over the other, in one commit.
        let link = try #require(try await engine.value(of: "draft", in: entries))
        edits = EntryEdits(limit: 2)
        #expect(edits.set("final", to: link) == true && edits.remove("draft") == true)
        entries = try await engine.commit(edits, onto: entries, of: self.files).entries
        disk.noteAnsweredCommit()

        // Cut off.
        let last = try await engine.truncate(LargeDraft(of: try await engine.largeValue(of: link)), to: 66_000)
        _ = try await engine.commit(last, as: "final", of: self.files)
        disk.noteAnsweredCommit()
        return disk
    }

    /// What every name stands for in the newest revision of `engine`, and which that is.
    private static func newest(
        of engine: borrowing StoreEngine<SimulatedMedium>
    ) async throws -> (revision: Int, files: Files) {
        let head = try await engine.head(of: files)
        var found: Files = [:]

        for row in try await StoredTree<EntryRow>(root: head?.entries).allRows(in: engine.space) {
            found[row.key] = try await engine.bytes(of: try await engine.largeValue(of: row.value))
        }

        return (Int(head?.revision ?? 0), found)
    }

    /// The power goes after every write and every flush. Every name then stands for what the last answered commit
    /// or the one in progress had it stand for, all names for the same one's: never both the old name and the
    /// new, and never neither. A store in use after it takes the next write, and keeps it.
    @Test func everyCutLeavesOneRevisionWhole() async throws {
        let events = try await Self.run().events
        let blank = SimulatedDisk.marked(blockCount: Self.blockCount).blocks
        let revisions = Self.revisions

        let found = try await withThrowingTaskGroup(of: (answered: Int, found: Set<Int>).self) { group in
            for count in 0...events.count {
                group.addTask {
                    let loss = PowerLoss(after: events.prefix(count), on: blank)
                    var random = SeededGenerator(seed: UInt64(count))
                    var numbers: Set<Int> = []

                    for fates in loss.fates(count: 3, using: &random) {
                        let disk = SimulatedDisk(loss.disk(after: fates))
                        var engine = try await disk.openEngine()
                        let (revision, files) = try await Self.newest(of: engine)
                        #expect(files == revisions[revision], "after \(count) events")
                        numbers.insert(revision)

                        let draft = try await engine.write([1, 2, 3], at: 0, to: LargeDraft(of: .empty))
                        _ = try await engine.commit(draft, as: "next", of: Self.files)
                        let after = try await Self.newest(of: try await disk.openEngine())
                        #expect(after.files == files.merging(["next": [1, 2, 3]]) { $1 }, "after \(count) events")
                    }

                    return (loss.answeredCommitCount, numbers)
                }
            }

            return try await group.reduce(into: []) { $0.append($1) }
        }

        for (answered, numbers) in found {
            #expect(numbers.isSubset(of: [answered, answered + 1]), "\(numbers) after \(answered) answered commits")
        }

        for number in 1..<revisions.count {
            #expect(
                found.contains { $0.found.contains(number) && $0.answered < number }, "revision \(number) unanswered")
        }
    }
}
