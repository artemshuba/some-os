import _Concurrency

/// Making room in a store beside its clients: letting old revisions go, finding everything that is still
/// reached, and freeing the rest.
///
/// It goes in steps, each a call, so that commits may come between any two. What they store after the
/// walk began is marked as they take its blocks. All else they can reach was there when it began, in the
/// two publications or the pins it started from, and is found.
extension StoreEngine where Medium: ~Copyable {
    /// A cycle begins once no more than one block of this many of the pool is left for clients.
    private static var lowPoolShare: Int { 8 }

    /// And no more than one of this many that the last cycle left them, so that a full store is not walked
    /// over again and again for nothing.
    private static var lowSweptShare: Int { 2 }

    /// The most zones one step frees blocks in.
    private static var sweepZoneCount: Int { 16 }

    /// Whether a cycle is under way.
    public var isReclaiming: Bool { cycle != nil }

    /// Whether so little room is left that a cycle should begin.
    public var needsReclaiming: Bool {
        let reserve = space.layout.workingReserve + StoreLayout.emergencyReserve
        let swept = max(0, current.sweptFreeBlockCount - reserve)
        return ordinaryFreeBlockCount < min(space.layout.pool.count / Self.lowPoolShare, swept / Self.lowSweptShare)
    }

    // MARK: - Pins

    /// Somebody who may keep objects from being freed, with none yet.
    public mutating func makePinHolder() -> PinHolder {
        pins.makeHolder()
    }

    /// Keeps the object of `link`, and all it leads to, from being freed until `holder` lets go.
    ///
    /// Whoever was given a link that no pin of theirs leads to calls this before anybody else uses the
    /// engine: a revision's entries, and an object that was stored and is in no revision yet.
    ///
    /// - Precondition: `holder` did not let go.
    public mutating func pin(_ link: StoredLink, for holder: PinHolder) {
        pins.pin(link, for: holder)
    }

    /// Keeps what `new` leads to for `holder` in place of `old`, the same large value before it was written to;
    /// nil of either stands for none. The value is no revision's yet, or `new` is nil and it never will be.
    ///
    /// - Precondition: `holder` did not let go.
    public mutating func replacePin(of old: LargeValue?, with new: LargeValue?, for holder: PinHolder) {
        pins.replace(old?.chunks.root, with: new?.chunks.root, for: holder)
    }

    /// Lets go of everything `holder` pinned.
    public mutating func release(_ holder: PinHolder) {
        pins.release(holder)
    }

    // MARK: - The cycle

    /// Begins a cycle that makes room, unless one is under way. ``reclaim()`` then takes it on. A scrub that is
    /// under way ends: clients may wait for the room.
    public mutating func startReclaiming(_ limits: ReclaimLimits = ReclaimLimits()) {
        guard cycle == nil, !hasEnded else {
            return
        }

        stopScrubbing()
        var next = ReclaimCycle(limits: limits)
        next.selection = HistorySelection(of: current, limits: limits.walk)
        cycle = next
        startMarks(limits)
    }

    /// Ends the cycle under way, which frees nothing more. A scrub keeps its marks and pins.
    public mutating func stopReclaiming() {
        guard scrub == nil else {
            return
        }

        cycle = nil
        space.marks = nil
        pins.endKeeping()
    }

    /// Takes the cycle under way on by one step, and returns what it came to when that was the last. Nil
    /// when there is more to do, and when no cycle is under way.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)``, ``StoreFailure/medium`` and ``StoreFailure/ended``. The
    ///   cycle is over then, and freed nothing it was not sure of.
    public mutating func reclaim() async throws(StoreFailure) -> ReclaimOutcome? {
        guard !hasEnded else {
            stopReclaiming()
            throw .ended
        }

        guard var cycle = cycle.take() else {
            return nil
        }

        do throws(StoreFailure) {
            guard try await goOn(with: &cycle) else {
                stopReclaiming()
                return cycle.outcome
            }
        } catch {
            stopReclaiming()
            throw error
        }

        self.cycle = cycle
        return nil
    }

    /// Starts marks with no block marked.
    mutating func startMarks(_ limits: ReclaimLimits) {
        walkCount += 1
        space.marks = BlockMarks(layout: space.layout, pass: walkCount, pageLimit: limits.markPageCount)
    }

    /// Takes `cycle` on by one step, and returns whether there is more to do.
    private mutating func goOn(with cycle: inout ReclaimCycle) async throws(StoreFailure) -> Bool {
        if cycle.selection != nil {
            if try await cycle.selection?.step(pins: pins, in: &space) == false {
                cycle.pruning = cycle.selection.map { HistoryPruning($0.choices) }
                cycle.selection = nil
            }
        } else if cycle.pruning != nil {
            try await prune(&cycle)
        } else if cycle.walk != nil {
            if try await cycle.walk?.step(pins: pins, in: &space) == false {
                pins.endKeeping()
                cycle.walk = nil
                cycle.sweptZone = 0
            }
        } else if let zone = cycle.sweptZone {
            return try await sweep(from: zone, &cycle)
        } else {
            try await startWalk(&cycle)
        }

        return true
    }

    /// Lets the next revisions go that were not chosen.
    private mutating func prune(_ cycle: inout ReclaimCycle) async throws(StoreFailure) {
        guard var pruning = cycle.pruning, let name = pruning.name else {
            cycle.pruning = nil
            return
        }

        let dropped = try await pruning.next(of: try await history(of: name), in: space)

        guard !dropped.isEmpty else {
            cycle.pruning = pruning
            return
        }

        do throws(StoreFailure) {
            try await removeRevisions(dropped, of: name)
            cycle.outcome.droppedRevisionCount += dropped.count
            cycle.pruning = pruning
        } catch .full {
            // What does not go now takes room until the next cycle, which chooses anew.
            if cycle.pruning?.shrinkBatches() == false {
                cycle.pruning = nil
                cycle.outcome.hasPrunedAll = false
            }
        }
    }

    /// Lets revisions `revisions` of the collection `name`, in their order, go from its history. What
    /// still has one open keeps it.
    ///
    /// - Throws: What ``commit(_:onto:of:keepsHistory:)`` throws.
    mutating func removeRevisions(_ revisions: [UInt64], of name: StoreName) async throws(StoreFailure) {
        guard !hasEnded else {
            throw .ended
        }

        let older = try await history(of: name)
        let edits = revisions.map { TreeEdit<HistoryRow>.remove($0) }
        let nodeCount =
            try await older.nodeCount(toApply: edits, in: space)
            + histories.nodeCount(toApply: historyEdits(name, true, older), in: space)

        // Making room may use the working reserve.
        let neededBlockCount = nodeCount * StoreEngine.copyCount + StoreLayout.emergencyReserve

        guard neededBlockCount <= freeBlockCount else {
            throw .full(needing: neededBlockCount)
        }

        let left = try await older.applying(edits, in: &space)

        guard left != older else {
            return
        }

        let histories = try await histories.applying(historyEdits(name, true, left), in: &space)
        try await publish(heads: nil, histories: histories.root)
    }

    /// Starts the walk over everything the store must keep: what the current publication and the one before
    /// it lead to, and what the open sessions do.
    private mutating func startWalk(_ cycle: inout ReclaimCycle) async throws(StoreFailure) {
        // Published again, the same takes the place of the one before, and what only that led to is free to
        // go: the histories with the revisions that were let go. Both then lead to the same.
        if let previous, RootWalk.roots(of: previous) != RootWalk.roots(of: current) {
            try await checkpoint()
        }

        // No client's call comes between these: from here on what is taken is marked, and what is let go
        // stays until the walk came to it.
        startMarks(cycle.limits)
        pins.keepReleased()
        let walk = StoreWalk(marking: .protected, limits: cycle.limits.walk)
        cycle.walk = RootWalk(walk, from: RootWalk.roots(of: current))
    }

    /// Frees what the walk did not find in the next zones from `zone`, durably, and returns whether there
    /// are more.
    private mutating func sweep(
        from zone: Int,
        _ cycle: inout ReclaimCycle
    ) async throws(StoreFailure) -> Bool {
        let zones = zone..<min(space.layout.zoneCount, zone + Self.sweepZoneCount)
        let isLast = zones.upperBound == space.layout.zoneCount
        var freedCount = 0
        var failure: StoreFailure?

        do throws(StoreFailure) {
            for zone in zones {
                freedCount += try await sweep(zone)
            }
        } catch {
            failure = error
        }

        // Also when one zone failed: what the others have free now is not to be taken before that is durable.
        if freedCount > 0 || isLast && failure == nil {
            try await publish(
                heads: nil, histories: current.histories,
                sweptFreeBlockCount: isLast && failure == nil ? space.blocks.freeBlockCount : nil)
        }

        if let failure {
            throw failure
        }

        // A zone is never gone through twice: blocks it has free now are taken again.
        cycle.outcome.freedBlockCount += freedCount
        cycle.sweptZone = zones.upperBound
        return !isLast
    }

    /// Frees what the walk did not find in the zone `zone`, and returns how many blocks that are.
    private mutating func sweep(_ zone: Int) async throws(StoreFailure) -> Int {
        guard space.layout.initialFreeBlockCount(of: MapPlace(level: 0, index: zone)) > 0 else {
            return 0
        }

        guard let marks = try await space.marks?.page(ofZone: zone, on: space.medium) else {
            throw .medium
        }

        // The walk is done, so a mark that is not final is not one it left.
        guard marks.isSettled else {
            throw .damaged(block: space.layout.scratch.lowerBound)
        }

        return try await space.blocks.free(allBut: marks, on: space.medium)
    }
}
