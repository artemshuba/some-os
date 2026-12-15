/// A client's object a store wrote, and the buffer it came in, given back.
public struct StoredObject<Buffer: StoreBuffer & ~Copyable>: ~Copyable, Sendable {
    /// The object's name and where it lies.
    public let link: StoredLink

    /// The buffer the object was given in, with nothing in it after the object.
    let buffer: Buffer

    /// The object of `link`, given in `buffer`.
    init(link: StoredLink, buffer: consuming Buffer) {
        self.link = link
        self.buffer = buffer
    }

    /// Takes the buffer out.
    public consuming func takeBuffer() -> Buffer {
        buffer
    }
}
