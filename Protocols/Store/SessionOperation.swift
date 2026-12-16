import SwiftOS

/// What a client asks of an open session (``SessionRequest``).
public enum SessionOperation: UInt8, Transferable, BitwiseCopyable {
    /// Which object the entry of a name stands for, and how large it is. An answer without a digest
    /// says there is no such entry.
    case find

    /// How large the object of a digest is.
    case measure

    /// Read the object of a digest into the request's buffer, as large as the object.
    case read

    /// Store the object in the request's buffer.
    case put

    /// Have the entry of a name stand for the object of a digest.
    case set

    /// Remove the entry of a name.
    case remove

    /// Have another name stand for what the entry of a name does, and remove that one.
    case rename

    /// How many bytes the large value of a name has. An answer without a number says there is none.
    case length

    /// Read a run of a large value's bytes into the request's buffer.
    case readRun

    /// Put the bytes in the request's buffer into a large value.
    case writeRun

    /// Leave a large value its first bytes alone, as many as the run's offset says.
    case truncate

    /// Have the entries be those of an earlier revision.
    case restore

    /// Make the entries the collection's next revision. The session then reads that revision.
    case commit
}
