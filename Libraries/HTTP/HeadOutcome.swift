/// Where the parse of a request's head stands after a byte.
public enum HeadOutcome: Equatable, Sendable {
    /// The head goes on; the parser needs the next byte.
    case needsMore

    /// The empty line ended a head that passed every check.
    case complete(RequestHead)

    /// The head is refused with `status`, before anything it asks for is done. The connection should
    /// close after the answer: the rest of the request cannot be framed.
    case rejected(HTTPStatus)
}
