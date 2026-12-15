/// A client's object a store wrote, and the buffer it came in, given back.
struct StoredObject<Buffer: StoreBuffer & ~Copyable>: ~Copyable, Sendable {
    /// The object's name and where it lies.
    let link: StoredLink

    /// The buffer the object was given in.
    let buffer: Buffer

    /// The object of `link`, given in `buffer`.
    init(link: StoredLink, buffer: consuming Buffer) {
        self.link = link
        self.buffer = buffer
    }

    /// Takes the buffer out.
    consuming func takeBuffer() -> Buffer {
        buffer
    }
}
