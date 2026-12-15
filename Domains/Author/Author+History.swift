import Store
import SwiftOS

/// What the author does with the older revisions of its document.
extension Author {
    /// Goes back to the oldest revision there is as a new revision, which must hold what that does, and checks
    /// that the revision it leaves is still there. A revision the collection did not come to is refused.
    static func goBack(
        on store: borrowing Store, _ grant: borrowing AuthorGrant
    ) async throws(StoreError) {
        var transaction = try await store.begin()
        let left = transaction.base
        let document = try await transaction.read(Keys.welcome, using: grant.allowance)
        let isRefused = await isRefusedRevision(left + 1, of: store, in: &transaction)

        let oldest = try await restoreOldest(of: store, in: &transaction)
        let expected = try await transaction.read(Keys.welcome, using: grant.allowance)
        let back = try await transaction.commit()
        let first = try await back.read(Keys.welcome, using: grant.allowance)
        let isFirstEdition = oldest > 1 || first?.edition == 1

        let behind = try await store.snapshot(revision: left)
        let isKept = try await behind.read(Keys.welcome, using: grant.allowance) == document
        let isRight = isRefused && isKept && isFirstEdition && first == expected && back.revision == left + 1

        await grant.console.write(
            isRight
                ? "went back to edition \(first?.edition ?? 0) as revision \(back.revision), and revision \(left) still holds edition \(document?.edition ?? 0)"
                : "went back, and found something else")
    }

    /// Restores the oldest revision of `store` that is kept in `transaction`, and returns its number. One that
    /// goes to make room after it was found is not asked for again.
    private static func restoreOldest(
        of store: borrowing Store, in transaction: inout Transaction
    ) async throws(StoreError) -> UInt64 {
        while true {
            var oldest = transaction.base

            while let older = try await store.revision(before: oldest) {
                oldest = older
            }

            do throws(StoreError) {
                try await transaction.restore(revision: oldest)
                return oldest
            } catch {
                guard error == .noSuchRevision else {
                    throw error
                }
            }
        }
    }

    /// Whether `revision`, which the collection did not come to, is refused both to read from `store` and to
    /// restore in `transaction`.
    private static func isRefusedRevision(
        _ revision: UInt64, of store: borrowing Store, in transaction: inout Transaction
    ) async -> Bool {
        do throws(StoreError) {
            _ = try await store.snapshot(revision: revision)
            return false
        } catch {
            guard error == .noSuchRevision else {
                return false
            }
        }

        do throws(StoreError) {
            try await transaction.restore(revision: revision)
            return false
        } catch {
            return error == .noSuchRevision
        }
    }
}
