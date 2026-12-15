/// Where a life of the storage domain faults on purpose, in a commit or while it makes room, for the boot to
/// show what the next life then finds.
public enum StorageFault: Equatable, Sendable {
    /// Every object is written, and nothing is flushed. The next life finds the old root.
    case beforeFlush

    /// Every object is durable, and nothing says that there is a new root. The next life finds the old
    /// one.
    case beforeSuperblock

    /// The first copy of the new superblock is on its way to the disk domain, which serves it before
    /// anything the next life asks. The next life finds the new root by that copy, and writes the second.
    case superblockQueued

    /// The new root is durable, and the client was not told. The next life finds it.
    case beforeAnswer

    /// It has made room for `turn` steps less one. The next life finds the store as the last publication left
    /// it, with every revision a client may ask for, and begins anew.
    case makingRoom(turn: Int)

    /// It makes room that a client waits for. The client finds its channel closed, and asks the next life.
    case whileAwaited
}
