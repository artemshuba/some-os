import Store
import SwiftOS

/// A transaction whose commit a task cancelled in time starts, and so sends, but never hears of.
actor PendingCommit {
    /// The transaction; nil once its commit started.
    private var transaction: Transaction?

    /// The commit of `transaction`.
    init(_ transaction: consuming Transaction) {
        self.transaction = consume transaction
    }

    /// Commits in a task that is cancelled before it starts to wait for the answer; returns what the
    /// commit threw, or nil when it was answered all the same.
    func runCancelled() async -> StoreError? {
        await withTaskGroup(of: StoreError?.self) { group in
            group.cancelAll()
            group.addTask { await self.commit() }
            return await group.next() ?? nil
        }
    }

    /// Commits, and returns the error; nil when there is none.
    private func commit() async -> StoreError? {
        guard let transaction = transaction.take() else {
            return nil
        }

        do throws(StoreError) {
            _ = try await transaction.commit()
            return nil
        } catch {
            return error
        }
    }
}
