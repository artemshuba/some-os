/// The status codes a static site answers with (RFC 9110, section 15, and RFC 6585 for 431).
public enum HTTPStatus: UInt16, Equatable, Sendable {
    /// The target was found, and its representation follows.
    case ok = 200

    /// The request is malformed, or its framing is ambiguous.
    case badRequest = 400

    /// No resource has the target's path.
    case notFound = 404

    /// The method is not `GET` or `HEAD`.
    case methodNotAllowed = 405

    /// The head did not arrive in time.
    case requestTimeout = 408

    /// The request has content, which a static site does not take.
    case contentTooLarge = 413

    /// The request line is longer than the server reads.
    case uriTooLong = 414

    /// The head is longer than the server reads.
    case fieldsTooLarge = 431

    /// The request has a transfer coding, which the server does not decode.
    case notImplemented = 501

    /// What the target is made of cannot be read now, and may be later.
    case serviceUnavailable = 503

    /// The major version is not 1.
    case versionNotSupported = 505

    /// The reason phrase of the status line, as the registry names the code.
    public var reason: String {
        switch self {
        case .ok: "OK"
        case .badRequest: "Bad Request"
        case .notFound: "Not Found"
        case .methodNotAllowed: "Method Not Allowed"
        case .requestTimeout: "Request Timeout"
        case .contentTooLarge: "Content Too Large"
        case .uriTooLong: "URI Too Long"
        case .fieldsTooLarge: "Request Header Fields Too Large"
        case .notImplemented: "Not Implemented"
        case .serviceUnavailable: "Service Unavailable"
        case .versionNotSupported: "HTTP Version Not Supported"
        }
    }
}
