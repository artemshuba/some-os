/// A client's object a store read: its bytes, and where what it links to lies.
public struct ReadObject<Buffer: StoreBuffer & ~Copyable>: ~Copyable, Sendable {
    /// The objects it links to. Their places are for the store alone: nothing of them is in the buffer.
    public let links: [StoredLink]

    /// The object's blocks, with nothing in them after it.
    private let buffer: Buffer

    /// The object in `buffer`, which links to `links`.
    init(in buffer: consuming Buffer, links: [StoredLink]) {
        self.buffer = buffer
        self.links = links
    }

    /// Takes the blocks out.
    public consuming func takeBuffer() -> Buffer {
        buffer
    }
}
