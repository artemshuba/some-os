import SwiftOS

/// What a client asks of a disk (``BlockRequest``).
public enum BlockOperation: UInt8, Transferable, BitwiseCopyable {
    /// Say what the disk is: how many sectors, and what it does with writes.
    case measure

    /// Read sectors into the request's buffer.
    case read

    /// Write the request's buffer to sectors.
    case write

    /// Make every write the disk has answered durable: on the medium, not in a cache.
    case flush
}
