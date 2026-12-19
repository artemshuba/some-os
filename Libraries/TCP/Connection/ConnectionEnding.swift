/// How a connection came to its end.
public enum ConnectionEnding: Equatable, Sendable {
    /// Each side closed, and each got all the other sent.
    case finished

    /// The peer reset the connection, or began another in its place. What it had sent and was not read
    /// is lost.
    case reset

    /// This side gave the connection up.
    case aborted

    /// The peer stopped answering, or left the connection half closed for too long.
    case unanswered
}
