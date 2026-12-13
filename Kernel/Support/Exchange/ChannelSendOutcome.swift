/// What became of a send.
public enum ChannelSendOutcome<Waiter> {
    /// The message is queued; `waking` is a receiver waiting for one, now out of the queue of
    /// waiters, for the caller to wake.
    case sent(waking: Waiter?)

    /// The channel is full: the message was not queued.
    case full

    /// Nobody will receive: the message was not queued.
    case closed
}
