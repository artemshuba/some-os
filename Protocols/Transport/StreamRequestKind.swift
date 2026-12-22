import someOS

/// What a server asks of a stream.
public enum StreamRequestKind: Equatable, Transferable, BitwiseCopyable {
    /// Fill the page of the request with what has come, once something has.
    case read

    /// Send the first bytes of the page of the request, as many as this says: at least one, and no more
    /// than the page holds.
    case write(Int)

    /// End the bytes to the peer after those written.
    case finish

    /// The lane the request goes on.
    public var lane: StreamLane {
        switch self {
        case .read: .read
        case .write, .finish: .write
        }
    }
}
