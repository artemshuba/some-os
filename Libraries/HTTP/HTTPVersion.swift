/// The protocol version of a request, of those a server of HTTP/1.1 answers (RFC 9112, section 2.3).
public enum HTTPVersion: Equatable, Sendable {
    /// `HTTP/1.0`, whose requests may leave out `Host`.
    case http10

    /// `HTTP/1.1`, or a later minor version of HTTP/1, which a server answers as 1.1.
    case http11
}
