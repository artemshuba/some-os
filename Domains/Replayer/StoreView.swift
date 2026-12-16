import Store
import StoreFormat
import SwiftOS

/// What a snapshot and a transaction are both read by.
protocol StoreView: ~Copyable {
    func read<Value: StoredValue>(
        _ key: Key<Value>, using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> Value?

    func read<Value: StoredValue>(
        _ object: ObjectID<Value>, using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> Value

    func length(of key: LargeKey) async throws(StoreError) -> UInt64?

    func read(
        _ key: LargeKey, at offset: UInt64, count: Int, using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> LargeBytes
}

extension Snapshot: StoreView {}

extension Transaction: StoreView {}
