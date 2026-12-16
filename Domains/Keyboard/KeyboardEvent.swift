import someOS

/// Readiness follows the last initial submission, before the first key.
public enum KeyboardEvent: BitwiseCopyable, Transferable {
    case ready
    case byte(UInt8)
}
