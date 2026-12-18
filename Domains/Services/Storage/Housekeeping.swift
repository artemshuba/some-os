import Store
import StoreFormat

/// When the storage domain makes room in its store, and who waits for it.
///
/// A cycle (`StoreEngine.startReclaiming`) begins when little room is left, or when a client was refused for
/// want of it, and only if something changed since the last one began: the same cycle again would find the
/// same. Its end answers every client that waits, each by the room there is then.
struct Housekeeping {
    /// A client that waits for the end of a cycle.
    private struct Waiting {
        /// The client.
        let waiter: SpaceWaiter

        /// Whether one cycle ended for it already, and it waits for the next.
        var hadSecondChance = false
    }

    /// The most clients that wait at once: each holds a capability of the domain's.
    private static let maximumWaiterCount = 16

    /// Whether a cycle is to begin, or goes on.
    private(set) var isUnderWay = false

    /// Whether a client waits for its end.
    var isAwaited: Bool { !waiters.isEmpty }

    /// How often something happened after which a session that was open may be all that keeps an object:
    /// something was stored, a commit was done, or a cycle ended.
    private(set) var changeCount: UInt64 = 0

    /// How many blocks are free, as the engine said last.
    var freeBlockCount: Int

    /// What the cycles came to that were finished.
    private(set) var report = HousekeepingReport()

    /// The store's blocks that can ever be free.
    private let poolBlockCount: Int

    /// Whether something changed since the last cycle began.
    private var hasChanged = true

    /// Why the last cycle came to nothing; nil when it was finished.
    private var failure: StoreFailure?

    /// Whether nobody runs cycles any more.
    private var isOver = false

    /// The clients that wait for the cycle's end.
    private var waiters: [Waiting] = []

    /// Whether another cycle may find what the last did not: not after damage, which it would find again.
    private var isWorthwhile: Bool {
        if case .damaged = failure {
            return false
        }

        return hasChanged && !isOver
    }

    /// The housekeeping of a store of which `poolBlockCount` blocks can ever be free, and `freeBlockCount` are.
    init(poolBlockCount: Int, freeBlockCount: Int) {
        self.poolBlockCount = poolBlockCount
        self.freeBlockCount = freeBlockCount
    }

    // MARK: - Beginning

    /// Notes that a commit was done.
    mutating func noteCommit() {
        changeCount += 1
        hasChanged = true
    }

    /// Notes that something was stored that no revision has yet.
    mutating func noteStoring() {
        changeCount += 1
    }

    /// Notes that a transaction wrote over something it had stored, dropped it or went to other entries: nothing
    /// may lead to that any more.
    mutating func noteReplacing() {
        changeCount += 1
        hasChanged = true
    }

    /// Notes that the session with `hold` ended. One that only looked, while nothing else happened, kept
    /// nothing that others do not.
    mutating func noteEnd(of hold: SessionHold) {
        hasChanged = hasChanged || hold.openedAfter != changeCount
    }

    /// Has a cycle begin, unless one is under way or would find nothing new. Returns whether one is under
    /// way now.
    mutating func begin() -> Bool {
        guard !isUnderWay else {
            return true
        }

        guard isWorthwhile else {
            return false
        }

        hasChanged = false
        isUnderWay = true
        return true
    }

    /// Whether a client may wait that was refused for want of `neededBlockCount` free blocks, as a cycle goes on
    /// then. The refusal may be older than the last cycle's end: then there may be room already.
    mutating func makesRoom(for neededBlockCount: Int) -> Bool {
        neededBlockCount <= poolBlockCount && (begin() || neededBlockCount <= freeBlockCount)
    }

    // MARK: - Waiting

    /// Has `waiter` wait for a cycle's end; returns what to answer it at once when there is room already, or
    /// no cycle would find any. A ticket may be late, or from an earlier life of the domain: only what there is
    /// now counts.
    mutating func wait(_ waiter: SpaceWaiter) -> StoreResult? {
        guard let neededBlockCount = waiter.neededBlockCount else {
            return .refused
        }

        guard neededBlockCount > freeBlockCount, neededBlockCount <= poolBlockCount, begin() else {
            return result(forNeeding: neededBlockCount)
        }

        guard waiters.count < Self.maximumWaiterCount else {
            return .tooMany
        }

        waiters.append(Waiting(waiter: waiter))
        return nil
    }

    /// What a client hears that needs `blockCount` free blocks, and for which no cycle goes on any more.
    private func result(forNeeding blockCount: Int) -> StoreResult {
        if blockCount <= freeBlockCount {
            return .done
        }

        return failure.map { StoreResult($0) } ?? .full
    }

    // MARK: - Ending

    /// Notes that the cycle is over: it came to `outcome`, or to nothing because of `failure`. Returns who is
    /// to be answered now, and what.
    ///
    /// A client that came in the middle of it, as each does that was refused just before, may have let go of
    /// what it had stored too late for it. So when there is too little room still, and something changed, the
    /// client waits for one whole cycle more.
    mutating func end(_ outcome: ReclaimOutcome?, failure: StoreFailure?) -> [(SpaceWaiter, StoreResult)] {
        isUnderWay = false
        changeCount += 1
        self.failure = failure

        if let outcome {
            report.add(outcome)
            hasChanged = hasChanged || !outcome.hasPrunedAll
        }

        var settled: [(SpaceWaiter, StoreResult)] = []
        var left: [Waiting] = []

        for waiting in waiters {
            let result = result(forNeeding: waiting.waiter.neededBlockCount ?? 0)

            if result == .full && !waiting.hadSecondChance && begin() {
                left.append(Waiting(waiter: waiting.waiter, hadSecondChance: true))
            } else {
                settled.append((waiting.waiter, result))
            }
        }

        waiters = left
        return settled
    }

    /// Notes that nobody runs cycles from now on, because of `failure`. Returns who waited for one, and what
    /// to answer.
    mutating func stop(_ failure: StoreFailure) -> [(SpaceWaiter, StoreResult)] {
        isOver = true
        return end(nil, failure: failure)
    }
}
