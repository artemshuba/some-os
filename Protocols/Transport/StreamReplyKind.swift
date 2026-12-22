import someOS

/// What the network service answers on a stream.
public enum StreamReplyKind: Equatable, Transferable, BitwiseCopyable {
    /// The stream is open, to this peer. The first answer, and the only one without a request.
    case opened(StreamPeer)

    /// The page of the read holds this many bytes, at least one, from its start.
    case read(Int)

    /// The peer has ended its bytes, and all of them were read. The page of the read comes back empty.
    case ended

    /// The connection has taken every byte of the write, whose page comes back.
    case written

    /// The end follows the bytes written.
    case finished

    /// The request on this lane was given up, since the stream is over. Its page comes back.
    case returned(StreamLane)

    /// The stream is over: the connection was broken, or the server broke the rules. Nothing more
    /// comes, and nothing more is taken.
    case broken

    /// The lane of the answer, or nil for those of the whole stream.
    public var lane: StreamLane? {
        switch self {
        case .read, .ended, .returned(.read): .read
        case .written, .finished, .returned(.write): .write
        case .opened, .broken: nil
        }
    }
}
