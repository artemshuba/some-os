import someOS

/// Cumulative counts for one link lifetime.
public struct NetworkProgress: Transferable, BitwiseCopyable {
    /// All input frames including those rejected by this service.
    public internal(set) var received = 0

    /// Frames rejected during decoding, routing or port selection, or whose answer found no room.
    public internal(set) var dropped = 0

    /// Frames the driver could not pass on for want of a page, as its last receipt says.
    public internal(set) var missed = 0

    /// Successful driver receipts, including ARP requests and retries.
    public internal(set) var transmitted = 0

    /// UDP datagrams sent back, or held until their way back is known.
    public internal(set) var echoedDatagrams = 0
}
