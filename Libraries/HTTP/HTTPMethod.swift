/// The method of a request, as far as a static site tells methods apart (RFC 9110, section 9).
public enum HTTPMethod: Equatable, Sendable {
    /// `GET`: transfer the representation of the target.
    case get

    /// `HEAD`: the same fields as `GET`, without the content.
    case head

    /// Any other well-formed method token, which a static site does not allow.
    case other
}
