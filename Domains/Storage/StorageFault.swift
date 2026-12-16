/// Where a life of the storage domain faults on purpose, in a commit or while it makes room, for the boot to
/// show what the next life then finds.
public enum StorageFault: Equatable, Sendable {
    /// Its commit of the number `commit`, the first being 1, came to `point`.
    case committing(CommitPoint, commit: Int)

    /// It has made room for `turn` steps less one. The next life finds the store as the last publication left
    /// it, with every revision a client may ask for, and begins anew.
    case makingRoom(turn: Int)

    /// It makes room that a client waits for. The client finds its channel closed, and asks the next life.
    case whileAwaited
}
