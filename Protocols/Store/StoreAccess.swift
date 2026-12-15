import SwiftOS

/// What a client wants of a collection, or of the store it is in (``StoreRequest``).
public enum StoreAccess: UInt8, Transferable, BitwiseCopyable {
    /// To read one revision of it: the newest, or the one the request names.
    case read

    /// To make its next revision.
    case write

    /// To learn which revision is the newest before the one the request names. Opens no session.
    case revisionBefore

    /// To hear when the storage domain is done making room, with the ticket it gave. Opens no session.
    case waitForSpace
}
