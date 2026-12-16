/// What the kernel found for a receive.
package enum ReceiveResult {
    /// The oldest message was handed to the receive's unboxing; its capabilities are now the
    /// receiver's.
    case received

    /// Nothing queued yet.
    case empty

    /// Nothing queued, and no sender is left.
    case closed
}
