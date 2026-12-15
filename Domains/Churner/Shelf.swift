import Store
import StoreFormat
import SwiftOS

/// One collection of the churner's, as one life of the storage domain serves it.
///
/// A class: two tasks may use it at once.
final class Shelf: Sendable {
    /// How many leaves a transaction stores when there is room.
    private static let batchSize = 32

    /// How many times fewer the next stores when there is none for so many.
    private static let batchDivisor = 4

    /// How many leaves a transaction removes.
    private static let removalSize = 256

    /// More blocks than are free while there are leaves, and fewer than its store of 1,024 has in all: who waits
    /// for so many waits for a whole cycle.
    private static let unmetBlockCount = 900

    /// The right to the collection.
    let store: Store

    /// The pages the values are read into and written from.
    private let allowance: PageAllowance

    /// The collection that `right` is to, with values in pages of `allowance`.
    init(_ right: consuming Sender<StoreRequest>, using allowance: consuming PageAllowance) {
        store = Store(right)
        self.allowance = allowance
    }

    // MARK: - The churn

    /// Replaces the page, commit after commit, until the collection is at `target`, and waits for room where
    /// it is refused. `log` hears of every commit.
    ///
    /// - Throws: what ended it: ``StoreError/full`` too, as there is always room to make in here.
    func churn(to target: UInt64, of collection: Int, telling log: ChurnLog) async throws(StoreError) {
        let first = try await store.snapshot().revision

        // Past its target, the collection has commits that the log does not follow.
        guard first <= target else {
            return
        }

        await log.begin(collection, at: first)

        while try await store.snapshot().revision < target {
            do throws(StoreError) {
                await log.note(try await replacePage(), of: collection)
            } catch {
                guard case .reclaiming(let ticket) = error else {
                    throw error
                }

                await log.noteWait()
                try await store.waitForSpace(ticket)
            }
        }
    }

    /// Commits a page that bears the number of the revision it makes, and returns that number.
    private func replacePage() async throws(StoreError) -> UInt64 {
        var transaction = try await store.begin()
        try await transaction.set(Keys.page, to: Page(of: transaction.base + 1), using: allowance)
        return try await transaction.commit().revision
    }

    /// The oldest revision that is kept, when it and `snapshot` hold the pages they were committed with; nil
    /// when one does not.
    func oldestRevision(beside snapshot: borrowing Snapshot) async throws(StoreError) -> UInt64? {
        let oldest = try await oldestSnapshot()
        let isOldestWhole = try await holdsItsPage(oldest)
        let isOtherWhole = try await holdsItsPage(snapshot)
        return isOldestWhole && isOtherWhole ? oldest.revision : nil
    }

    /// A snapshot of the oldest revision that is kept. One that goes to make room before it is opened is not
    /// asked for again.
    private func oldestSnapshot() async throws(StoreError) -> Snapshot {
        while true {
            var oldest = try await store.snapshot().revision

            while let older = try await store.revision(before: oldest) {
                oldest = older
            }

            do throws(StoreError) {
                return try await store.snapshot(revision: oldest)
            } catch {
                guard error == .noSuchRevision else {
                    throw error
                }
            }
        }
    }

    /// Whether `snapshot` holds the page its revision was committed with.
    private func holdsItsPage(_ snapshot: borrowing Snapshot) async throws(StoreError) -> Bool {
        let page = try await snapshot.read(Keys.page, using: allowance)
        return snapshot.revision == 0 ? page == nil : page == Page(of: snapshot.revision)
    }

    // MARK: - The leaves

    /// How many leaves there are. They are numbered from 0 on, without a gap, so the first that is not there
    /// is looked for by halves.
    func leafCount() async throws(StoreError) -> Int {
        let snapshot = try await store.snapshot()
        var present = 0
        var absent = 1

        while try await snapshot.read(try Keys.leaf(absent - 1), using: allowance) != nil {
            present = absent
            absent *= 2
        }

        while absent - present > 1 {
            let middle = (present + absent) / 2

            if try await snapshot.read(try Keys.leaf(middle - 1), using: allowance) == nil {
                absent = middle
            } else {
                present = middle
            }
        }

        return present
    }

    /// Adds leaves after the first `count`, fewer at a time where so many do not fit, until there is no room
    /// for one more. Returns how many there are then.
    func fill(after count: Int, telling log: ChurnLog) async throws(StoreError) -> Int {
        var count = count
        var size = Self.batchSize

        while size > 0 {
            do throws(StoreError) {
                try await add(count..<count + size)
                count += size
            } catch {
                switch error {
                case .reclaiming(let ticket):
                    await log.noteWait()

                    if try await !hasRoom(after: ticket) {
                        size = Self.batch(after: size)
                    }
                case .full:
                    size = Self.batch(after: size)
                default:
                    throw error
                }
            }
        }

        return count
    }

    /// How many leaves to try with after `size` did not fit; none after one.
    private static func batch(after size: Int) -> Int {
        size > 1 ? max(1, size / batchDivisor) : 0
    }

    /// Stores the leaves `numbers`, and commits them as as many entries.
    func add(_ numbers: Range<Int>) async throws(StoreError) {
        var transaction = try await store.begin()

        for number in numbers {
            try await transaction.set(try Keys.leaf(number), to: Leaf(number), using: allowance)
        }

        _ = try await transaction.commit()
    }

    /// Stores the leaf `number` in a transaction, waits for a whole cycle with that open, and commits it then.
    func addAcrossCycle(_ number: Int, telling log: ChurnLog) async throws(StoreError) {
        var transaction = try await store.begin()
        let observer = try await store.snapshot()
        let leaf = try await put(Leaf(number), in: &transaction, telling: log)

        // A cycle begins only when something changed, as when a session ends that was there before the leaf.
        Self.letGo(observer)
        await log.noteWait()
        _ = try await hasRoom(after: SpaceTicket(neededBlockCount: Self.unmetBlockCount, storedBlockCount: 0))

        try await transaction.set(try Keys.leaf(number), to: leaf)
        _ = try await transaction.commit()
    }

    /// Stores `leaf` in `transaction`, which stays open while it waits for room.
    private func put(
        _ leaf: Leaf, in transaction: inout Transaction, telling log: ChurnLog
    ) async throws(StoreError) -> ObjectID<Leaf> {
        while true {
            do throws(StoreError) {
                return try await transaction.put(leaf, using: allowance)
            } catch {
                guard case .reclaiming(let ticket) = error else {
                    throw error
                }

                await log.noteWait()
                try await store.waitForSpace(ticket)
            }
        }
    }

    /// Ends `snapshot`.
    private static func letGo(_ snapshot: consuming Snapshot) {}

    /// Removes the entries of the leaves `numbers` in one commit, and returns the snapshot that gives.
    func remove(_ numbers: Range<Int>) async throws(StoreError) -> Snapshot {
        var transaction = try await store.begin()

        for number in numbers {
            try await transaction.remove(try Keys.leaf(number))
        }

        return try await transaction.commit()
    }

    /// Removes all `count` leaves, and waits for room where it is refused.
    func removeAll(_ count: Int, telling log: ChurnLog) async throws(StoreError) {
        var count = count

        while count > 0 {
            let first = max(0, count - Self.removalSize)

            do throws(StoreError) {
                _ = try await remove(first..<count)
                count = first
            } catch {
                guard case .reclaiming(let ticket) = error else {
                    throw error
                }

                await log.noteWait()
                try await store.waitForSpace(ticket)
            }
        }
    }

    /// Whether `snapshot` holds the leaves `numbers` as they were stored.
    func holds(_ numbers: Range<Int>, in snapshot: borrowing Snapshot) async throws(StoreError) -> Bool {
        for number in numbers where try await snapshot.read(try Keys.leaf(number), using: allowance) != Leaf(number) {
            return false
        }

        return true
    }

    // MARK: - Waiting

    /// Waits with `ticket`, and returns whether there is room then.
    func hasRoom(after ticket: SpaceTicket) async throws(StoreError) -> Bool {
        do throws(StoreError) {
            try await store.waitForSpace(ticket)
            return true
        } catch {
            guard error == .full else {
                throw error
            }

            return false
        }
    }
}
