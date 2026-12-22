/// The parts of a request's head that a static site acts on, once the head has passed every check of
/// ``RequestHeadParser``.
public struct RequestHead: Equatable, Sendable {
    /// The method of the request line.
    public let method: HTTPMethod

    /// The path of the target, which starts with `/`, without its query. An absolute-form target is
    /// reduced to its path (RFC 9112, section 3.2.2).
    public let path: [UInt8]

    /// The version of the request line.
    public let version: HTTPVersion

    /// The head of a request for `path` by `method` in `version`.
    public init(method: HTTPMethod, path: [UInt8], version: HTTPVersion) {
        self.method = method
        self.path = path
        self.version = version
    }
}
