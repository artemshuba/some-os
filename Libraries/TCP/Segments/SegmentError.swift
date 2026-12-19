/// Why bytes are no TCP segment. The receiver drops them.
public enum SegmentError: Error, Equatable, Sendable {
    /// The bytes end before the header does.
    case truncated

    /// The header's length is less than its fixed part takes.
    case invalidLength

    /// An option's length is less than the option takes, or runs past the header (RFC 9293, MUST-7).
    case invalidOption
}
