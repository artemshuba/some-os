/// What the kernel did with a sent message.
package enum SendResult: Sendable {
    /// Queued; the message's capabilities are the kernel's until it is received.
    case sent

    /// Not queued: the channel is full.
    case full

    /// Not queued: nobody will receive.
    case closed
}
