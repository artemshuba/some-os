// expect-error: 'transaction' is borrowed and cannot be consumed
import Store

/// Keeps a second copy of a transaction, which could be committed beside the first.
func copy(_ transaction: borrowing Transaction) -> Transaction {
    transaction
}
