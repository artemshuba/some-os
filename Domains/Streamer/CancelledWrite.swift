import Store
import SwiftOS

/// A write whose task is cancelled while it waits for the answer: the storage domain may do it all the same,
/// for the transaction alone.
actor CancelledWrite {
    /// The collection.
    private let reel: Reel

    /// The film the transaction writes over.
    private let film: Film

    /// The transaction; nil while the write has it, and for good when the write never came to it.
    private var transaction: Transaction?

    /// A write over the start of `film` in `transaction`, of `reel`.
    init(over film: Film, in transaction: consuming Transaction, of reel: Reel) {
        self.reel = reel
        self.film = film
        self.transaction = consume transaction
    }

    /// Writes in a task that is cancelled before it starts to wait for the answer. Returns whether it gave up,
    /// and the transaction then goes on with all of the bytes or none. The transaction is dropped.
    func run() async throws(StoreError) -> Bool {
        let gaveUp = await withTaskGroup(of: Bool.self) { group in
            group.cancelAll()
            group.addTask { await self.write() }
            return await group.next() ?? false
        }

        guard let transaction = transaction.take() else {
            return false
        }

        let count = LargeKey.maximumTransferByteCount
        let found = try await transaction.read(Reel.film, at: 0, count: count, using: reel.allowance)
        return try await transaction.length(of: Reel.film) == film.byteCount && gaveUp && isOneOfBoth(found)
    }

    /// Whether `found` is a whole run of the film's first bytes, or of those written over them.
    private nonisolated func isOneOfBoth(_ found: borrowing LargeBytes) -> Bool {
        found.withBytes { bytes in
            bytes.count == LargeKey.maximumTransferByteCount
                && (film.holds(bytes, at: 0) || bytes.indices.allSatisfy { bytes[$0] == film.change[UInt64($0)] })
        }
    }

    /// Writes other bytes over the film's first, and returns whether that was cancelled.
    private func write() async -> Bool {
        guard var transaction = transaction.take() else {
            return false
        }

        var isCancelled = false

        do throws(StoreError) {
            let count = LargeKey.maximumTransferByteCount
            try await transaction.write(
                Reel.film, at: 0, count: count, from: try reel.pages(holding: film.change, at: 0, count: count))
        } catch {
            isCancelled = error == .cancelled
        }

        self.transaction = consume transaction
        return isCancelled
    }
}
