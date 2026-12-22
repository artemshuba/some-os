import someOS

/// Why an operation of a stream or a listener did not happen.
public enum StreamError: Error, Equatable {
    /// The connection was reset, gave up on its peer, or broke the rules. Nothing more comes on it.
    case broken

    /// The network service is gone, and every stream and listener of its life with it.
    case closed

    /// The task was cancelled while it waited. What it asked for goes on, and the next operation of the
    /// same lane takes its outcome.
    case cancelled

    /// The deadline came first. What was asked for goes on, as after ``cancelled``.
    case timedOut

    /// There was no page or capability for the operation.
    case outOfResources

    /// What the channel's `error` means for a stream that was found `broken` or not.
    init(_ error: ChannelError, broken: Bool) {
        switch error {
        case .closed: self = broken ? .broken : .closed
        case .cancelled: self = .cancelled
        case .outOfSlots, .invalidCapacity: self = .outOfResources
        }
    }
}
