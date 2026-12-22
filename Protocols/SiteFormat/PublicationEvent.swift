/// What ``PublicationParser`` found next.
public enum PublicationEvent: Equatable, Sendable {
    /// The parser took every byte it was given.
    case needsMore

    /// What is asked for. It comes once, before any content.
    case request(PublicationRequest)

    /// The bytes of `range` in those given are the content of the file `file` from `offset` on. Whoever stores
    /// them does not know yet whether they are right.
    case content(Range<Int>, file: Int, offset: UInt64)

    /// All of the file `file` came, and is what its digest says.
    case fileEnded(Int)

    /// The publication is refused, and stays so whatever follows.
    case refused(PublicationRefusal)
}
