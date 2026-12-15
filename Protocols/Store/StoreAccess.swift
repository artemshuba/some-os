import SwiftOS

/// What a client wants of a collection when it opens a session on it (``StoreRequest``).
public enum StoreAccess: UInt8, Transferable, BitwiseCopyable {
    /// To read one revision of it: the newest, or the one the request names.
    case read

    /// To make its next revision.
    case write
}
