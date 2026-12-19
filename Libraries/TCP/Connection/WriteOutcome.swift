/// What a write to a connection did.
public enum WriteOutcome: Equatable, Sendable {
    /// The connection took the first so many bytes: none when its queue is full.
    case accepted(Int)

    /// The connection takes no bytes: it is not established yet, or this side has closed it, or it is
    /// over.
    case refused
}
