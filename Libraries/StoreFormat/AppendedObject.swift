/// An object a store holds, and the buffer it came in, given back.
public struct AppendedObject<Buffer: StoreBuffer & ~Copyable>: ~Copyable, Sendable {
    /// The object's digest.
    public let digest: Digest

    /// The buffer the object was given in.
    public let buffer: Buffer

    /// The object of `digest`, given in `buffer`.
    init(digest: Digest, buffer: consuming Buffer) {
        self.digest = digest
        self.buffer = buffer
    }

    /// Takes the buffer out.
    public consuming func takeBuffer() -> Buffer {
        buffer
    }
}
