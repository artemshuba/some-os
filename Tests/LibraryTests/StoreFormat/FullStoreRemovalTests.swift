import Testing

@testable import StoreFormat

/// A store too full for anything new still lets things be removed, and gets its room back by that.
struct FullStoreRemovalTests {
    /// The blocks of the stores here.
    private static let blockCount = 1_500

    /// The last reserve: what removing one name may take.
    private static let emergencyReserve = 98

    /// Both reserves together in a store of ``blockCount`` blocks.
    private static let reserves = 2 * emergencyReserve

    /// How many rows a leaf has at most.
    private static var leafCapacity: Int { EntryRow.leafCapacity }

    /// How many names the collection has, which fill more than thirty-three leaves.
    private static var nameCount: Int { 34 * leafCapacity - 10 }

    /// The collection.
    private static var notes: StoreName { "notes" }

    /// The name `number`.
    private static func name(_ number: Int) -> StoreName {
        StoreName(stringLiteral: "entry \(10_000 + number)")
    }

    /// The removal of the names `numbers`.
    private static func removal(of numbers: some Sequence<Int>) -> [TreeEdit<EntryRow>] {
        numbers.map { .remove(name($0)) }
    }

    /// A store with a collection of ``nameCount`` names that stand for one object of sixteen blocks, and a
    /// collection of one name. Then all but `freeBlockCount` blocks are taken, for nothing.
    private static func filledEngine(
        on disk: SimulatedDisk,
        leaving freeBlockCount: Int
    ) async throws -> StoreEngine<SimulatedMedium> {
        var engine = try await disk.openEngine()
        _ = try await engine.commit(SampleDocument(title: "other"), as: "entry", of: "others")
        let value = try await engine.put(SampleDocument(title: "shared", body: [UInt8](repeating: 1, count: 60_000)))
        let rows = (0..<nameCount).map { TreeEdit.put(EntryRow(name: name($0), value: value)) }
        _ = try await engine.commit(rows, onto: nil, of: notes)
        try await leave(freeBlockCount, in: &engine)
        return engine
    }

    /// Takes all blocks of `engine`'s store but `freeBlockCount`, for nothing.
    private static func leave(_ freeBlockCount: Int, in engine: inout StoreEngine<SimulatedMedium>) async throws {
        while engine.freeBlockCount > freeBlockCount {
            _ = try await engine.space.blocks.takeBlock(for: .primary, on: engine.space.medium)
        }

        try #require(engine.freeBlockCount == freeBlockCount)
    }

    /// Whether `engine` has no room for `edits` to the newest revision of the collection `name`, and says
    /// so with a count it does not have.
    private static func refuses(
        _ edits: [TreeEdit<EntryRow>],
        of name: StoreName = notes,
        in engine: inout StoreEngine<SimulatedMedium>
    ) async throws -> Bool {
        let before = engine.freeBlockCount

        do throws(StoreFailure) {
            _ = try await engine.commit(edits, onto: try await engine.head(of: name)?.entries, of: name)
            return false
        } catch .full(let needing) {
            return needing > before && engine.freeBlockCount == before
        }
    }

    /// One name of each leaf goes at once, which copies every one of them: more than a small fixed reserve
    /// would hold. Nothing that stores anything is let into the reserves.
    @Test func manyLeavesChangeAtOnceInTheWorkingReserve() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await Self.filledEngine(on: disk, leaving: Self.reserves)
        let value = try #require(try await engine.head(of: "others")?.entries)
        let other = try #require(try await engine.value(of: "entry", in: value))
        let leaves = stride(from: 0, to: Self.nameCount, by: Self.leafCapacity)

        #expect(try await Self.refuses([.put(EntryRow(name: "new", value: other))], in: &engine))
        #expect(try await Self.refuses([.put(EntryRow(name: "new", value: other))], of: "others", in: &engine))
        #expect(try await Self.refuses(Self.removal(of: [1]) + [.put(EntryRow(name: "b", value: other))], in: &engine))

        let revision = try #require(try await engine.head(of: Self.notes)).revision
        #expect(try await Self.refuses(Self.removal(of: leaves), in: &engine) == false)
        #expect(engine.freeBlockCount < Self.reserves - 2 * 33, "more than 33 leaves in two copies")
        #expect(engine.freeBlockCount >= Self.emergencyReserve)

        let head = try #require(try await engine.head(of: Self.notes))
        let left = try await StoredTree<EntryRow>(root: head.entries).allRows(in: engine.space)
        #expect(head.revision == revision + 1 && left.count == Self.nameCount - 34)
        try await engine.reclaimAll()
        try await engine.checkNothingElseIsTaken(on: disk, "after the removal")
    }

    /// With nothing but the last reserve left, one name that is there goes, and nothing else does: no name
    /// that is not, no two, and nothing that goes back to older entries.
    @Test func oneNameGoesWithTheLastReserveAlone() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await Self.filledEngine(on: disk, leaving: Self.emergencyReserve)
        let before = try #require(try await engine.head(of: Self.notes))

        #expect(try await Self.refuses(Self.removal(of: [7, 8]), in: &engine))
        #expect(try await Self.refuses([.remove("no such name")], in: &engine))
        await #expect(throws: StoreFailure.self) { try await engine.commit([], onto: nil, of: Self.notes) }
        await #expect(throws: StoreFailure.self) {
            try await engine.commit(Self.removal(of: [7]), onto: nil, of: Self.notes)
        }
        #expect(engine.freeBlockCount == Self.emergencyReserve)

        #expect(try await Self.refuses(Self.removal(of: [7]), in: &engine) == false)
        #expect(engine.freeBlockCount < Self.emergencyReserve)
        let after = try #require(try await engine.head(of: Self.notes))
        #expect(after.revision == before.revision + 1)
        #expect(try await engine.value(of: Self.name(7), in: after.entries) == nil)
        #expect(try await engine.value(of: Self.name(8), in: after.entries) != nil)

        // The revision before was not kept, and is there for nobody.
        #expect(try await engine.revision(before: after.revision, of: Self.notes) == nil)
        await #expect(throws: StoreFailure.noSuchRevision) {
            try await engine.revision(before.revision, of: Self.notes)
        }

        let opened = try await disk.openEngine()
        #expect(try await opened.head(of: Self.notes) == after)
        try await engine.reclaimAll()
        #expect(engine.freeBlockCount > 2 * Self.reserves)
        try await engine.checkNothingElseIsTaken(on: disk, "after one name went")
    }

    /// A removal from an older revision's entries goes back to them, which is no mere removal: what they have
    /// and the newest do not would be kept again.
    @Test func goingBackIsNoRemoval() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await Self.filledEngine(on: disk, leaving: 2 * Self.reserves)
        let older = try #require(try await engine.head(of: Self.notes))
        let newer = try await engine.commit(
            Self.removal(of: [3]), onto: older.entries, of: Self.notes, keepsHistory: true)
        try await Self.leave(Self.emergencyReserve, in: &engine)

        await #expect(throws: StoreFailure.self) {
            try await engine.commit(Self.removal(of: [7]), onto: older.entries, of: Self.notes, keepsHistory: true)
        }
        #expect(try await engine.head(of: Self.notes) == newer)
        #expect(try await Self.refuses(Self.removal(of: [7]), in: &engine) == false)
    }

    /// One removal after another is done in the reserves, with no cycle between them.
    @Test func manyRemovalsFollowEachOtherWithNoCycle() async throws {
        let disk = SimulatedDisk.marked(blockCount: Self.blockCount)
        var engine = try await Self.filledEngine(on: disk, leaving: Self.reserves)
        var count = 0

        while try await !Self.refuses(Self.removal(of: [count]), in: &engine) {
            count += 1
        }

        #expect(count > 10, "\(count) removals")
        let left = try await engine.entryCount(of: Self.notes)
        #expect(left == Self.nameCount - count)
    }

    /// What a removal takes from the last reserve is never more than it, in trees of any shape.
    @Test func removingOneNameIsWithinTheLastReserve() async throws {
        let disk = SimulatedDisk.marked(blockCount: 8_000)
        var engine = try await Self.filledEngine(on: disk, leaving: 7_000)
        var random = SeededGenerator(seed: 1)
        var names = Set(0..<Self.nameCount)

        for _ in 0..<150 {
            let before = engine.freeBlockCount
            let number = try #require(names.randomElement(using: &random))
            names.remove(number)
            let entries = try await engine.head(of: Self.notes)?.entries
            _ = try await engine.commit(Self.removal(of: [number]), onto: entries, of: Self.notes, keepsHistory: true)
            #expect(before - engine.freeBlockCount <= Self.emergencyReserve)
        }
    }

    /// The value of the last name that stands for it goes. It takes its room until another commit, however
    /// often room is made, since the state before the last commit still has it, and a session its own.
    @Test func whatWasRemovedStaysUntilTheNextCommitAndTheLastSession() async throws {
        let disk = SimulatedDisk.marked(blockCount: 768)
        var engine = try await disk.openEngine()
        let body = [UInt8](repeating: 1, count: 60_000)
        let first = try await engine.commit(
            SampleDocument(title: "large", body: body), as: "large", of: Self.notes, keepsHistory: false)
        let holder = engine.makePinHolder()
        engine.pin(try #require(first.entries), for: holder)
        let second = try await engine.commit(
            [.remove("large")], onto: first.entries, of: Self.notes, keepsHistory: false)

        for _ in 0..<3 {
            #expect(try await engine.reclaimAll().freedBlockCount < 16)
            #expect(try await engine.documents(in: first.entries)["large"]?.body == body)
        }

        // The next commit lets the state before go, and the session still has it.
        _ = try await engine.commit([], onto: second.entries, of: Self.notes, keepsHistory: false)
        #expect(try await engine.reclaimAll().freedBlockCount < 16)
        engine.release(holder)
        #expect(try await engine.reclaimAll().freedBlockCount >= 16)
        try await engine.checkNothingElseIsTaken(on: disk, "after the session let go")
    }
}

extension StoreEngine where Medium == SimulatedMedium {
    /// How many entries the newest revision of the collection `name` has.
    fileprivate func entryCount(of name: StoreName) async throws -> Int {
        try await StoredTree<EntryRow>(root: try await head(of: name)?.entries).allRows(in: space).count
    }
}
