import SwiftOS

/// What the storage service tells the domain's main task, which decides when the domain ends.
enum StorageEnding: UInt8, Transferable, BitwiseCopyable {
    /// A client and all its sessions let go.
    case clientLeft

    /// A commit, or what makes room, failed while it was being published, so nobody knows which root the disk holds. The
    /// domain must end: going on with the old tail could write over what the new root reaches.
    case storeEnded
}
