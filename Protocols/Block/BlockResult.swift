import SwiftOS

/// How a disk answered a request (``BlockReply``).
public enum BlockResult: UInt8, Transferable, BitwiseCopyable {
    /// Done: read, written or flushed.
    case done

    /// The sectors reach past the disk's end. The disk refused the request before its device saw it.
    case outOfRange

    /// The disk is read-only, and the request wrote. Refused before the device saw it.
    case readOnly

    /// A read or a write came without a buffer, or with one whose size is not a multiple of a sector.
    /// Refused before the device saw it.
    case invalidBuffer

    /// The device failed the request: an I/O error.
    case deviceError

    /// The device does not do what the request asked.
    case unsupported

    /// The disk could not reach its device: it lost it, had no page for the request's header, or its
    /// device said it wrote less than the request's answer.
    case unavailable
}
