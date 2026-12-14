/// What became of a send.
public enum ChannelSendOutcome<Waiter> {
    /// The message is queued; `waking` are the receivers that waited for one, now out of the queue
    /// of waiters, first to wait first, for the caller to wake.
    case sent(waking: [Waiter])

    /// The channel is full: the message was not queued.
    case full

    /// Nobody will receive: the message was not queued.
    case closed
}
