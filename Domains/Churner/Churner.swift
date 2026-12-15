import Store
import StoreFormat
import SwiftOS

/// A client that has the storage domain make room, again and again: it commits far more than the store
/// holds, and requires that no commit is lost or done twice, whatever the room and whenever the storage
/// domain ends.
///
/// Two tasks first replace a page each, in a collection that keeps its history and in one that keeps none,
/// beside a snapshot that must stay what it is. Then it fills the store with leaves until there is no room at
/// all, under a snapshot too; removes some there; lets the snapshot go, which must give room; waits for room,
/// and gives a wait up; and removes every leaf for the next round.
///
/// Only a kernel built with `SELFTEST_STORAGE_SPACE` starts it, on a store of its own over a small disk.
/// `Tests/Boot/check-store.py` knows what it leaves.
public enum Churner: DomainProgram {
    public static let name: StaticString = "churner"

    /// The pages of its allowance: each of two tasks holds one value of three at a time.
    public static let allowancePages = 8

    /// How many commits each task makes in a round.
    private static let commitCount: UInt64 = 60

    /// The collection that keeps its history, and the one that keeps none, as the log counts them.
    private static let ledgerIndex = 0
    private static let scratchIndex = 1

    /// How many leaves go one by one while the store is full: the room kept for removals has to do for all.
    private static let removedLeafCount = 6

    /// How many leaves a transaction wants that is to be refused.
    private static let refusedLeafCount = 64

    /// How often one is tried: room may be made while it stores them, and then only the next finds none.
    private static let refusalAttemptCount = 8

    public static func run(_ grant: borrowing ChurnerGrant) async {
        let log = ChurnLog(collectionCount: 2)
        var targets: (ledger: UInt64, scratch: UInt64)?

        while let ledger = await shelf(from: grant.ledgers, grant),
            let scratch = await shelf(from: grant.scratches, grant)
        {
            do throws(StoreError) {
                let goal: (ledger: UInt64, scratch: UInt64)

                if let targets {
                    goal = targets
                } else {
                    goal = (
                        try await ledger.store.snapshot().revision + commitCount,
                        try await scratch.store.snapshot().revision + commitCount
                    )
                    targets = goal
                }

                try await churn(ledger, to: goal.ledger, scratch, to: goal.scratch, telling: log, grant)
                try await press(scratch, telling: log, grant)
                await finish(log, grant)
                return
            } catch {
                switch error {
                case .closed, .outcomeUnknown:
                    await grant.console.write("lost the storage domain, and goes on with the next")
                case .full:
                    await grant.console.write("found no room where some can be made")
                    return
                default:
                    await grant.console.write("was refused what it may do")
                    return
                }
            }
        }

        await grant.console.write("lost its store: the storage domain is gone")
    }

    /// The collection whose right comes next from `stores`; nil when no life of the storage domain comes.
    private static func shelf(
        from stores: borrowing Receiver<Sender<StoreRequest>>, _ grant: borrowing ChurnerGrant
    ) async -> Shelf? {
        guard let right = try? await stores.receive(), let allowance = try? grant.allowance.duplicate() else {
            return nil
        }

        return Shelf(right, using: allowance)
    }

    /// Writes the last line: whether every commit it was told of was there, once.
    private static func finish(_ log: ChurnLog, _ grant: borrowing ChurnerGrant) async {
        await grant.console.write(
            await log.isRight
                ? "removed every leaf, lost no commit and made none twice, and waited for room \(log.waitCount) times"
                : "lost a commit, or made one twice")
    }

    // MARK: - The churn

    /// Has two tasks at once bring `ledger` and `scratch` to their targets, while a snapshot of the ledger is
    /// open; then checks that and the oldest revision the ledger keeps.
    private static func churn(
        _ ledger: Shelf, to ledgerTarget: UInt64, _ scratch: Shelf, to scratchTarget: UInt64,
        telling log: ChurnLog, _ grant: borrowing ChurnerGrant
    ) async throws(StoreError) {
        let held = try await ledger.store.snapshot()
        let errors = await withTaskGroup(of: StoreError?.self) { group in
            group.addTask { await Self.failure(of: ledger, to: ledgerTarget, ledgerIndex, telling: log) }
            group.addTask { await Self.failure(of: scratch, to: scratchTarget, scratchIndex, telling: log) }
            return [await group.next() ?? nil, await group.next() ?? nil].compactMap { $0 }
        }

        // When the storage domain's end is not all that went wrong, the other error says more.
        if let error = errors.first(where: { !isEnd($0) }) ?? errors.first {
            throw error
        }

        let oldest = try await ledger.oldestRevision(beside: held)
        await grant.console.write(
            oldest != nil
                ? "made its commits beside a snapshot of revision \(held.revision), which is whole, as is the oldest left, \(oldest ?? 0)"
                : "found another page than the one committed")
    }

    /// Why `shelf` did not come to `target`; nil when it did.
    private static func failure(
        of shelf: Shelf, to target: UInt64, _ index: Int, telling log: ChurnLog
    ) async -> StoreError? {
        do throws(StoreError) {
            try await shelf.churn(to: target, of: index, telling: log)
            return nil
        } catch {
            return error
        }
    }

    /// Whether `error` says that the storage domain ended.
    private static func isEnd(_ error: StoreError) -> Bool {
        switch error {
        case .closed, .outcomeUnknown: true
        default: false
        }
    }

    // MARK: - The pressure

    /// Fills the store with leaves in `scratch`, works on it while it is full, and removes them all.
    private static func press(
        _ scratch: Shelf, telling log: ChurnLog, _ grant: borrowing ChurnerGrant
    ) async throws(StoreError) {
        let first = try await scratch.fill(after: try await scratch.leafCount(), telling: log)
        let pinned = try await removeUnderSnapshot(of: scratch, first, telling: log, grant)
        let last = try await scratch.fill(after: pinned, telling: log)

        await grant.console.write(
            last > pinned
                ? "found room once it let the snapshot go, for \(last - pinned) leaves"
                : "found no room though it let the snapshot go")

        try await wait(in: scratch, after: last, telling: log, grant)
        try await storeAcrossCycle(in: scratch, telling: log, grant)
        try await scratch.removeAll(try await scratch.leafCount(), telling: log)
    }

    /// Removes the last of `count` leaves one by one from the full store, under two snapshots that keep them:
    /// one it opened, and the one the first removal gave. Then fills the store again, and returns how many
    /// leaves there are.
    private static func removeUnderSnapshot(
        of scratch: Shelf, _ count: Int, telling log: ChurnLog, _ grant: borrowing ChurnerGrant
    ) async throws(StoreError) -> Int {
        let held = try await scratch.store.snapshot()
        let removed = count - removedLeafCount..<count
        let committed = try await scratch.remove(count - 1..<count)

        for number in removed.dropLast().reversed() {
            _ = try await scratch.remove(number..<number + 1)
        }

        let refilled = try await scratch.fill(after: removed.lowerBound, telling: log)
        let isKept = try await scratch.holds(removed, in: held)
        let isKeptByCommit = try await scratch.holds(removed.dropLast(), in: committed)

        await grant.console.write(
            isKept && isKeptByCommit && refilled < count
                ? "filled the store, and removed \(removedLeafCount) leaves there one by one, which a snapshot kept: no room for as many, \(refilled) of \(count)"
                : "filled the store, and found room that a snapshot keeps")
        return refilled
    }

    /// Is refused leaves after the first `count` in `scratch` while room is made; waits for it and gives up,
    /// and waits again while it has the storage domain do something else.
    private static func wait(
        in scratch: Shelf, after count: Int, telling log: ChurnLog, _ grant: borrowing ChurnerGrant
    ) async throws(StoreError) {
        _ = try await scratch.remove(count - 1..<count)

        guard let ticket = try await ticket(forLeavesAfter: count - 1, in: scratch) else {
            await grant.console.write("was never told to wait for room")
            return
        }

        let gaveUp = await PendingWait(shelf: scratch, ticket: ticket).runCancelled()
        let isServed = await PendingWait(shelf: scratch, ticket: ticket).isServedMeanwhile()
        await log.noteWait()

        await grant.console.write(
            gaveUp && isServed
                ? "gave up a wait for room, and was served while it waited again"
                : "was not served while it waited for room")
    }

    /// Stores a leaf in `scratch` in a transaction that stays open through a whole cycle, commits it after
    /// that, and fills the store: the leaf must be what it was.
    private static func storeAcrossCycle(
        in scratch: Shelf, telling log: ChurnLog, _ grant: borrowing ChurnerGrant
    ) async throws(StoreError) {
        let count = try await scratch.leafCount()
        _ = try await scratch.remove(count - refusedLeafCount..<count)
        let number = count - refusedLeafCount
        try await scratch.addAcrossCycle(number, telling: log)
        _ = try await scratch.fill(after: number + 1, telling: log)
        let snapshot = try await scratch.store.snapshot()

        await grant.console.write(
            try await scratch.holds(number..<number + 1, in: snapshot)
                ? "committed what it had stored before room was made"
                : "lost what it had stored when room was made")
    }

    /// The ticket that a transaction is given which wants more leaves after the first `count` than there is room
    /// for; nil when none is.
    private static func ticket(forLeavesAfter count: Int, in scratch: Shelf) async throws(StoreError) -> SpaceTicket? {
        for _ in 0..<refusalAttemptCount {
            do throws(StoreError) {
                try await scratch.add(count..<count + refusedLeafCount)
                return nil
            } catch {
                if case .reclaiming(let ticket) = error {
                    return ticket
                }

                guard error == .full else {
                    throw error
                }
            }
        }

        return nil
    }
}
