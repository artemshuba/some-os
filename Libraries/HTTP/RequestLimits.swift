/// How many bytes the head of one request may take before the server refuses it.
public struct RequestLimits: Equatable, Sendable {
    /// The longest request line, without its line ending; a longer one is refused with 414.
    public static let standardRequestLineByteCount = 2048

    /// The longest head, every byte counted from the first; a longer one is refused with 431.
    public static let standardHeadByteCount = 8192

    /// The longest request line, without its line ending.
    public let requestLineByteCount: Int

    /// The longest head, request line and field lines and their endings included.
    public let headByteCount: Int

    /// Limits of `requestLineByteCount` and `headByteCount`; nil unless the request line fits in the
    /// head with room for its ending and the empty line after it.
    public init?(
        requestLineByteCount: Int = standardRequestLineByteCount, headByteCount: Int = standardHeadByteCount
    ) {
        guard requestLineByteCount > 0, headByteCount >= requestLineByteCount + 4 else { return nil }

        self.requestLineByteCount = requestLineByteCount
        self.headByteCount = headByteCount
    }
}
