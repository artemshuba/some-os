/// What a task waits on: one side of a channel, or a device's interrupt line.
package enum WaitSide: Sendable {
    /// For room to send.
    case send

    /// For a message.
    case receive

    /// For the line's next interrupt.
    case interrupt

    /// Completion of one request on a shared device line.
    case completion(UInt64)
}
