/// What a cycle that made room came to.
public struct ReclaimOutcome: Equatable, Sendable {
    /// How many older revisions went.
    public internal(set) var droppedRevisionCount = 0

    /// How many blocks became free.
    public internal(set) var freedBlockCount = 0

    /// Whether every revision went that was to go. When there was no room left to write the histories
    /// without them, the next cycle goes on.
    public internal(set) var hasPrunedAll = true
}
