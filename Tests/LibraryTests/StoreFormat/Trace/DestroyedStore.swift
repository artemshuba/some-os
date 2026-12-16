import StoreTrace

@testable import StoreFormat

/// A copy of a store in which something has no whole copy any more: what it still shows must be right, and it must
/// say of the rest that it is damaged.
struct DestroyedStore: ~Copyable {
    /// An entry of a collection's newest revision.
    private struct Entry: Hashable {
        /// The collection.
        let collection: Int

        /// The name.
        let name: Int
    }

    /// The most older revisions of each collection that are read.
    private static let olderRevisionCount = 4

    /// The most blocks that go bad where it is not both copies of one thing.
    private static let maximumBlockCount: UInt32 = 4

    /// The session that reads.
    private static let reader = 0

    /// The store.
    private var target: EngineTarget

    /// What it held.
    private let model: TraceModel

    /// Whether both copies of the newest publication are bad. A loss of power while it was written leaves the same,
    /// so the store is then as it was one publication before.
    private let lacksNewest: Bool

    /// How many things were not readable.
    private var unreadableCount = 0

    /// Destroys something on a copy of the disk of `target`, which should hold `model`, as `step` chooses, and checks
    /// what becomes of it.
    static func check(
        _ step: TraceStep, insteadOf target: inout EngineTarget, _ model: TraceModel
    ) async throws(TraceInterruption) {
        let disk = SimulatedDisk(target.disk.blocks, damagedBlocks: target.disk.damagedBlocks)
        let published = try await target.published()

        for block in choose(step, of: published) where !disk.damagedBlocks.contains(block) {
            disk.damage(block)
        }

        target.faults.counts.destructionCount += 1
        let newest = target.engine.space.layout.publicationBlocks(slot: target.engine.current.slot)
        var store: DestroyedStore

        do throws(StoreFailure) {
            store = DestroyedStore(
                target: try await EngineTarget(on: disk, insteadOf: target), model: model,
                lacksNewest: disk.damagedBlocks.isSuperset(of: [newest.primary, newest.mirror]))
        } catch {
            // With its first publication a store loses all that says that it is one.
            let isRight = error == .notProvisioned ? target.engine.previous == nil : error.isDamage

            guard isRight, isAnythingLost(of: published.copies, on: disk) else {
                throw .wrong("a store with damaged blocks \(disk.damagedBlocks) does not open: \(error)")
            }

            target.faults.counts.closedCount += 1
            return
        }

        try await store.check()
        target.faults.counts.unreadableCount += store.unreadableCount
    }

    /// The blocks that `step` has go bad: both copies of something, or any few that something lies in.
    private static func choose(_ step: TraceStep, of published: ScrubbedStore) -> [Int] {
        var random = SeededGenerator(seed: UInt64(step.second))

        if step.first.isMultiple(of: 2), let pair = published.copies.randomElement(using: &random) {
            return [pair.primary, pair.mirror]
        }

        let blocks = published.copies.flatMap { [$0.primary, $0.mirror] } + published.singleBlocks
        return (0...step.second % maximumBlockCount).compactMap { _ in blocks.randomElement(using: &random) }
    }

    /// Whether both copies of one of `copies` are bad on `disk`.
    private static func isAnythingLost(of copies: [BlockPair], on disk: SimulatedDisk) -> Bool {
        let damagedBlocks = disk.damagedBlocks
        return copies.contains { damagedBlocks.contains($0.primary) && damagedBlocks.contains($0.mirror) }
    }

    /// Reads all of it, has it make room and scrub, and checks that neither takes anything away.
    private mutating func check() async throws(TraceInterruption) {
        let readable = try await readAll()

        do throws(StoreFailure) {
            try await target.engine.reclaimAll(target.limits)
        } catch {
            guard case .damaged = error else {
                throw .wrong("a cycle in a damaged store says \(error)")
            }
        }

        try await target.checkNothingReachedIsFree()

        guard try await readAll().isSuperset(of: readable) else {
            throw .wrong("a cycle in a damaged store took something away")
        }

        try await checkScrub()
    }

    /// Scrubs the store, and checks that what is lost is counted, and stays as it is.
    private mutating func checkScrub() async throws(TraceInterruption) {
        let published = try await target.published()
        let isPairLost = Self.isAnythingLost(of: published.copies, on: target.disk)
        let isLost = isPairLost || !target.disk.damagedBlocks.isDisjoint(with: published.singleBlocks)
        let lost = target.disk.damagedBlocks.intersection(published.singleBlocks)
            .union(
                published.copies.filter { target.disk.damagedBlocks.isSuperset(of: [$0.primary, $0.mirror]) }
                    .flatMap { [$0.primary, $0.mirror] })
        let report: ScrubReport

        do throws(StoreFailure) {
            report = try await target.engine.scrubAll(target.limits)
        } catch {
            throw .wrong("a scrub of a damaged store says \(error)")
        }

        guard report.isComplete, (report.lostCount > 0) == isLost, target.disk.damagedBlocks.isSuperset(of: lost) else {
            throw .wrong("a scrub of a store that lost blocks \(lost.sorted()) says \(report)")
        }
    }

    /// Reads every collection, and returns what is readable of the newest revisions. What is read is right.
    private mutating func readAll() async throws(TraceInterruption) -> Set<Entry> {
        var readable: Set<Entry> = []

        for collection in 0..<TraceModel.collectionCount {
            var limit: UInt64?

            for count in 0...Self.olderRevisionCount where limit != 0 {
                guard let revision = try await open(collection, before: limit) else {
                    break
                }

                let names = try await readEntries(of: collection, at: revision)

                if count == 0 {
                    readable.formUnion(names.map { Entry(collection: collection, name: $0) })
                }

                limit = revision
            }

            target.close(Self.reader)
        }

        return readable
    }

    /// Opens the newest revision of `collection` before `limit`, or of all, and returns its number; nil when the store
    /// says that this is damaged.
    private mutating func open(
        _ collection: Int, before limit: UInt64?
    ) async throws(TraceInterruption) -> UInt64? {
        let revision: UInt64
        target.close(Self.reader)

        do throws(TraceInterruption) {
            revision = try await target.open(Self.reader, on: collection, before: limit)
        } catch {
            try note(error)
            return nil
        }

        let newest = model.newest(of: collection)

        guard limit != nil || revision == newest || lacksNewest && revision + 1 == newest else {
            throw .wrong("a damaged store has revision \(revision) of \(collection) as the newest, not \(newest)")
        }

        return revision
    }

    /// The names that are readable of those in revision `revision` of `collection`, which is open.
    private mutating func readEntries(
        of collection: Int, at revision: UInt64
    ) async throws(TraceInterruption) -> [Int] {
        guard let entries = model.entries(of: collection, at: revision) else {
            throw .wrong("a damaged store has revision \(revision) of \(collection), which never was")
        }

        var names: [Int] = []

        for name in 0..<TraceEntries.nameCount {
            do throws(TraceInterruption) {
                guard try await target.finds(entries[name], as: name, in: Self.reader) else {
                    throw .wrong("a damaged store has something else as name \(name) of \(collection)")
                }

                names.append(name)
            } catch {
                try note(error)
            }
        }

        return names
    }

    /// Counts `interruption` when it says that something is damaged.
    ///
    /// - Throws: `interruption`, when it says anything else.
    private mutating func note(_ interruption: TraceInterruption) throws(TraceInterruption) {
        guard case .failed = interruption else {
            throw interruption
        }

        unreadableCount += 1
    }
}

extension StoreFailure {
    /// Whether it says that something is damaged.
    fileprivate var isDamage: Bool {
        guard case .damaged = self else {
            return false
        }

        return true
    }
}
