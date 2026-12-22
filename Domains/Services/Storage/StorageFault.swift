/// Where a life of the storage domain faults on purpose, in a commit, while it makes room or for a client that
/// reads, for the boot to show what the next life then finds.
public enum StorageFault: Equatable, Sendable {
    /// Its commit of the number `commit`, the first being 1, came to `point`.
    case committing(CommitPoint, commit: Int)

    /// It has made room for `turn` steps less one. The next life finds the store as the last publication left
    /// it, with every revision a client may ask for, and begins anew.
    case makingRoom(turn: Int)

    /// It makes room that a client waits for. The client finds its channel closed, and asks the next life.
    case whileAwaited

    /// Its clients asked for a run of a large value for the time `count`, the first being 1. The client finds its
    /// session closed in the middle of the value.
    case reading(count: Int)
}
