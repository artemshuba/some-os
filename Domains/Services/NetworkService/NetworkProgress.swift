import someOS

/// Cumulative counts for one link lifetime. Drops here are above the link layer.
public struct NetworkProgress: Transferable, BitwiseCopyable {
    /// All input frames including those rejected by this service.
    public internal(set) var received = 0

    /// Frames rejected during decoding, routing or port selection.
    public internal(set) var dropped = 0

    /// Successful driver receipts, including ARP requests and retries.
    public internal(set) var transmitted = 0
}
