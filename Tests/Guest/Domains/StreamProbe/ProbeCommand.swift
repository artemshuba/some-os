/// What a peer asks the probe to do with its stream, in the first four bytes it sends.
enum ProbeCommand {
    /// Send back every byte, these four first, and end after the peer.
    case echo

    /// Wait for more bytes and run out of time, sleep, then send back what came meanwhile and after.
    case late

    /// Write a known pattern, a page at a time, each until a short deadline, and end.
    case slow

    /// Finish both directions and keep the stream after its last byte.
    case keep

    /// Read until the service is gone.
    case hold

    /// Write until the service is gone.
    case fill

    /// Write a few bytes, and fault.
    case drop

    /// How many bytes name a command.
    static let byteCount = 4

    /// The command that `bytes` start with, or nil when they name none.
    init?(_ bytes: Span<UInt8>) {
        guard bytes.count >= Self.byteCount else {
            return nil
        }

        switch (bytes[0], bytes[1], bytes[2], bytes[3]) {
        case (0x45, 0x43, 0x48, 0x4f): self = .echo  // "ECHO"
        case (0x4c, 0x41, 0x54, 0x45): self = .late  // "LATE"
        case (0x53, 0x4c, 0x4f, 0x57): self = .slow  // "SLOW"
        case (0x4b, 0x45, 0x45, 0x50): self = .keep  // "KEEP"
        case (0x48, 0x4f, 0x4c, 0x44): self = .hold  // "HOLD"
        case (0x46, 0x49, 0x4c, 0x4c): self = .fill  // "FILL"
        case (0x44, 0x52, 0x4f, 0x50): self = .drop  // "DROP"
        default: return nil
        }
    }
}
