import someOS

/// What the stream probe saw, for the boot thread to write.
public enum ProbeNote: UInt8, Transferable, BitwiseCopyable {
    /// The answer to a cancelled finish reached the next caller.
    case finishResumed

    /// A read ran out of time before anything came.
    case readTimedOut

    /// A write ran out of time after its bytes went, while the connection still took them.
    case writeTimedOut

    /// A write ran out of time before its bytes could go, and the stream kept them.
    case bytesKept

    /// An accept ended, since the listener's service is gone.
    case acceptEnded

    /// A read ended with the service, and the stream had nothing more to give.
    case readEnded

    /// A write ended with the service.
    case writeEnded

    /// Something came that the scenario does not allow.
    case unexpected
}
