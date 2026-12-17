import StoreTrace

@testable import StoreFormat

/// What must be so after any step, however the store came there.
extension EngineTarget {
    /// Checks that no block is free that anything leads to: neither for the engine, nor for whoever opens what is
    /// published.
    mutating func checkNothingReachedIsFree() async throws(TraceInterruption) {
        let blocks = disk.soundBlocks
        let medium = SimulatedMedium(disk: disk)
        let mayBeUnreadable = faults.explainsDamage
        var published = BlockMap(layout: engine.space.layout, current: engine.current.map, previous: .initial)

        for block in ReachedBlocks(of: engine.publications, and: engine.pinnedLinks, on: blocks).blocks {
            try await Self.checkIsTaken(block, &engine.space.blocks, on: medium, mayBeUnreadable)
        }

        for block in ReachedBlocks(of: engine.publications, on: blocks).blocks {
            try await Self.checkIsTaken(block, &published, on: medium, mayBeUnreadable)
        }
    }

    /// Checks that `maps` say that `block` is in use, or that they cannot be read when `mayBeUnreadable` is true.
    private static func checkIsTaken(
        _ block: Int, _ maps: inout BlockMap, on medium: SimulatedMedium, _ mayBeUnreadable: Bool
    ) async throws(TraceInterruption) {
        let isTaken: Bool

        do throws(StoreFailure) {
            isTaken = try await maps.isTaken(block, on: medium)
        } catch {
            guard case .damaged = error, mayBeUnreadable else {
                throw .wrong("the map of block \(block) cannot be read: \(error)")
            }

            return
        }

        guard isTaken else {
            throw .wrong("block \(block) is reached and free")
        }
    }

    /// Checks that just what is reached is in use.
    mutating func checkNothingElseIsTaken() async throws(TraceInterruption) {
        let reached = ReachedBlocks(of: engine.publications, and: engine.pinnedLinks, on: disk.soundBlocks).blocks
        let takenCount = engine.space.layout.pool.count - engine.space.blocks.freeBlockCount

        guard takenCount == reached.count else {
            throw .wrong("\(takenCount) blocks are in use and \(reached.count) are reached")
        }

        try await checkNothingReachedIsFree()
    }

    /// Checks that everything anything leads to is whole, and in both its copies.
    func checkEverythingIsWhole() async throws(TraceInterruption) {
        let damagedCopies = try await published().copies.filter {
            !disk.damagedBlocks.isDisjoint(with: [$0.primary, $0.mirror])
        }

        guard damagedCopies.isEmpty || faults.hasRefusedScrub else {
            throw .wrong("a scrub left blocks \(damagedCopies) as they were")
        }

        try await checkCopiesAreEqual()

        do {
            try await engine.checkEverythingReachedIsWhole()
        } catch {
            throw .wrong("not everything is whole: \(error)")
        }
    }

    /// Checks that all that has two copies has the same in both, but for what went bad: opening the store writes again
    /// what a loss of power tore, and nothing that either publication leads to may have been written over.
    func checkCopiesAreEqual() async throws(TraceInterruption) {
        let blocks = disk.blocks
        let damagedBlocks = disk.damagedBlocks

        for pair in try await published().copies where damagedBlocks.isDisjoint(with: [pair.primary, pair.mirror]) {
            guard blocks[pair.primary] == blocks[pair.mirror] else {
                throw .wrong("the copies in blocks \(pair.primary) and \(pair.mirror) differ")
            }
        }
    }

    /// Checks what a scrub that came to its end says: it may find bad copies, and mends them all when the disk refused
    /// it nothing.
    mutating func checkReport() throws(TraceInterruption) {
        let report = engine.scrubReport
        faults.endRefusal(on: disk)
        faults.counts.scrubCount += 1
        faults.counts.repairCount += report.repairedCopyCount

        let isWhole =
            report.lostCount == 0 && report.skippedCount == 0 && report.repairedCopyCount == report.badCopyCount

        guard report.isComplete, report.freeInUseCount == 0, isWhole || faults.hasRefusedScrub else {
            throw .wrong("a scrub says \(report)")
        }
    }

    /// Where everything lies that the publications lead to.
    func published() async throws(TraceInterruption) -> ScrubbedStore {
        do {
            return try await ScrubbedStore(of: engine.publications, on: SimulatedDisk(disk.soundBlocks))
        } catch {
            throw .wrong("what is published cannot be followed: \(error)")
        }
    }
}
