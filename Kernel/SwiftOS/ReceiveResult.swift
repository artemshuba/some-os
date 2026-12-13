/// What the kernel found for a receive.
package enum ReceiveResult {
    /// The oldest message's box; its capabilities are now the receiver's.
    case received(AnyObject)

    /// Nothing queued yet.
    case empty

    /// Nothing queued, and no sender is left.
    case closed
}
