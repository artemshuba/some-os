// expect-error: 'transaction' used after consume
import Store
import StoreFormat

/// Changes a transaction after its commit, where no revision would ever show it.
func changeAfterCommit<Value: StoredValue>(
    _ transaction: consuming Transaction, _ key: Key<Value>
) async throws(StoreError) {
    _ = try await transaction.commit()
    try await transaction.remove(key)
}
