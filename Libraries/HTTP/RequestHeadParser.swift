/// Reads the head of one request a byte at a time, as the bytes come, and checks it before anything
/// it asks for is done: the request line, the field lines and the framing of the content.
///
/// The parser keeps one line at a time, never more than its limits allow. Lines end in CR LF or a bare
/// LF; a bare CR anywhere else refuses the head (RFC 9112, section 2.2). Once the outcome is complete
/// or rejected, it stays so, whatever bytes follow.
public struct RequestHeadParser {
    /// How many empty lines may come before the request line, which a server should ignore
    /// (RFC 9112, section 2.2).
    private static let leadingEmptyLineLimit = 1

    private let limits: RequestLimits
    private var line: [UInt8] = []
    private var headByteCount = 0
    private var leadingEmptyLineCount = 0
    private var requestLine: RequestLine?
    private var fields = FieldSummary()
    private var outcome = HeadOutcome.needsMore

    /// A parser for a new request whose head may take what `limits` allow.
    public init(limits: RequestLimits) {
        self.limits = limits
    }

    /// Whether the method was HEAD, even when the request times out or is refused. Until the
    /// request line parses, its bytes still include the method and its separating space.
    public var isHeadRequest: Bool {
        if let requestLine { return requestLine.method == .head }
        return line.starts(with: "HEAD ".utf8)
    }

    /// Takes the next byte of the request, and says where the head stands.
    public mutating func receive(_ byte: UInt8) -> HeadOutcome {
        guard outcome == .needsMore else { return outcome }

        do throws(RequestRejection) {
            try take(byte)
        } catch {
            outcome = .rejected(error.status)
        }

        return outcome
    }

    /// Takes `bytes` in order, and says where the head stands after the last one it needed.
    public mutating func receive(contentsOf bytes: some Sequence<UInt8>) -> HeadOutcome {
        for byte in bytes {
            if receive(byte) != .needsMore { break }
        }

        return outcome
    }

    /// Adds `byte` to the head, and ends the line on a line feed.
    private mutating func take(_ byte: UInt8) throws(RequestRejection) {
        headByteCount += 1
        guard headByteCount <= limits.headByteCount else {
            throw RequestRejection(status: requestLine == nil ? .uriTooLong : .fieldsTooLarge)
        }

        guard byte == HTTPSyntax.lineFeed else {
            line.append(byte)

            // A last CR is not counted: it may turn out to be the line's ending.
            let length = line.last == HTTPSyntax.carriageReturn ? line.count - 1 : line.count
            if requestLine == nil, length > limits.requestLineByteCount {
                throw RequestRejection(status: .uriTooLong)
            }

            return
        }

        // A CR left inside the line is bare: no byte class of a request line or a field line takes it.
        if line.last == HTTPSyntax.carriageReturn { line.removeLast() }
        try end(line[...])
        line.removeAll(keepingCapacity: true)
    }

    /// Takes the complete line `text`, without its ending.
    private mutating func end(_ text: ArraySlice<UInt8>) throws(RequestRejection) {
        guard let requestLine else {
            if text.isEmpty {
                leadingEmptyLineCount += 1
                guard leadingEmptyLineCount <= Self.leadingEmptyLineLimit else {
                    throw RequestRejection(status: .badRequest)
                }
            } else {
                requestLine = try RequestLine(text)
            }

            return
        }

        guard text.isEmpty else {
            try fields.take(text)
            return
        }

        if let status = fields.refusal(for: requestLine.version) { throw RequestRejection(status: status) }
        outcome = .complete(
            RequestHead(method: requestLine.method, path: requestLine.path, version: requestLine.version))
    }
}
