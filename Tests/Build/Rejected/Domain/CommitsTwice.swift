// expect-error: 'transaction' consumed more than once
import Store

/// Commits a transaction twice: the second would make a revision nobody asked for.
func commitTwice(_ transaction: consuming Transaction) async throws(StoreError) {
    _ = try await transaction.commit()
    _ = try await transaction.commit()
}
