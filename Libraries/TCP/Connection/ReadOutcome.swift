/// What a read of a connection gave.
public enum ReadOutcome: Equatable, Sendable {
    /// So many bytes, at least one, at the start of the output.
    case bytes(Int)

    /// Nothing has come since the last read. More may.
    case empty

    /// Everything the peer sent before it closed has been read.
    case finished

    /// The connection ended before the peer closed it. No more will come.
    case broken
}
