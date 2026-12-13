/// Why a channel operation failed.
public enum ChannelError: Error, Equatable, Sendable {
    /// The other end is gone: no receiver for a send, no sender left and nothing queued for a
    /// receive.
    case closed

    /// The waiting task was cancelled.
    case cancelled

    /// The domain holds as many capabilities as it may.
    case outOfSlots

    /// A channel holds from 1 to ``maximumChannelCapacity`` messages.
    case invalidCapacity
}
