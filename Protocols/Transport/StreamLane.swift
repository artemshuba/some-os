import someOS

/// One of the two ways through a stream. Each has at most one request under way, and its answers come in
/// the order of its requests.
public enum StreamLane: Equatable, Transferable, BitwiseCopyable {
    /// Bytes from the peer.
    case read

    /// Bytes to the peer, and the end of them.
    case write
}
