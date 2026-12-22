/// What the field lines of a request say about its host and the framing of its content
/// (RFC 9112, sections 3.2 and 6).
struct FieldSummary {
    /// The digits a `Content-Length` may have: enough for any length, few enough not to overflow.
    private static let lengthDigitCount = 18

    private var hostCount = 0
    private var contentLength: Int?
    private var hasTransferCoding = false

    /// Takes the field line `line`, without its ending.
    ///
    /// - Throws: 400 for a line that is malformed, folded, or has whitespace before its colon, and for
    ///   a `Content-Length` that is not one decimal number, the same in every line that gives it.
    mutating func take(_ line: ArraySlice<UInt8>) throws(RequestRejection) {
        guard let colon = line.firstIndex(of: HTTPSyntax.colon) else { throw RequestRejection(status: .badRequest) }

        // An empty name covers a folded line, which starts with whitespace (RFC 9112, section 5.2), and
        // whitespace before the colon, which a server must refuse (section 5.1).
        let name = line[..<colon]
        guard !name.isEmpty, name.allSatisfy(HTTPSyntax.isToken) else {
            throw RequestRejection(status: .badRequest)
        }

        let value = Self.trimmed(line[(colon + 1)...])
        guard value.allSatisfy(HTTPSyntax.isFieldValue) else { throw RequestRejection(status: .badRequest) }

        try note(name, value)
    }

    /// The status the head must be refused with, given its `version`, once every field line is in;
    /// nil when the request may be served.
    func refusal(for version: HTTPVersion) -> HTTPStatus? {
        // Both framings at once could let a peer smuggle a second request (RFC 9112, section 6.1).
        if hasTransferCoding { return contentLength == nil ? .notImplemented : .badRequest }

        // HTTP/1.1 needs exactly one Host; HTTP/1.0 may leave it out (RFC 9112, section 3.2).
        if hostCount > 1 || (version == .http11 && hostCount == 0) { return .badRequest }

        if let contentLength, contentLength > 0 { return .contentTooLarge }
        return nil
    }

    /// `value` without the optional whitespace around it.
    private static func trimmed(_ value: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        guard let first = value.firstIndex(where: { !HTTPSyntax.isWhitespace($0) }),
            let last = value.lastIndex(where: { !HTTPSyntax.isWhitespace($0) })
        else {
            return value[value.endIndex...]
        }

        return value[first...last]
    }

    /// Notes the field `name` with `value`, when it is one that the summary counts.
    private mutating func note(_ name: ArraySlice<UInt8>, _ value: ArraySlice<UInt8>) throws(RequestRejection) {
        if HTTPSyntax.matches(name, "host") {
            hostCount += 1
        } else if HTTPSyntax.matches(name, "transfer-encoding") {
            hasTransferCoding = true
        } else if HTTPSyntax.matches(name, "content-length") {
            guard let length = HTTPSyntax.decimal(value, maximumDigits: Self.lengthDigitCount),
                contentLength == nil || contentLength == length
            else {
                throw RequestRejection(status: .badRequest)
            }

            contentLength = length
        }
    }
}
