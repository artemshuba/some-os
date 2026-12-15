/// Where in a commit a life of the storage domain faults on purpose, for the boot to show what the next
/// life then finds.
public enum StorageFault: Sendable {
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
}
