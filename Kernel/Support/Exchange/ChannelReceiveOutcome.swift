/// What a receive found.
public enum ChannelReceiveOutcome<Message, Waiter> {
    /// The oldest message, now out of the channel; `waking` is a sender waiting for room, now out of
    /// the queue of waiters, for the caller to wake.
    case received(Message, waking: Waiter?)

    /// No message, but a sender may still send one.
    case empty

    /// No message, and no sender is left.
    case closed
}
