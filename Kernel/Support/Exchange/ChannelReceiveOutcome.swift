/// What a receive found.
public enum ChannelReceiveOutcome<Message, Waiter> {
    /// The oldest message, now out of the channel; `waking` are the senders that waited for room,
    /// now out of the queue of waiters, first to wait first, for the caller to wake.
    case received(Message, waking: [Waiter])

    /// No message, but a sender may still send one.
    case empty

    /// No message, and no sender is left.
    case closed
}
