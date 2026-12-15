/// A client's object on its way into a store: whole blocks whose bytes were looked at, and nobody can
/// change any more.
///
/// It owns its buffer, so the digest is of the bytes that are written.
public struct ClientObject<Buffer: StoreBuffer & ~Copyable>: ~Copyable, Sendable {
    /// The object's name.
    public let digest: Digest

    /// What its first bytes say.
    let header: ObjectHeader

    /// Its blocks.
    private let buffer: Buffer

    /// The digests of the objects it links to.
    var links: [Digest] {
        buffer.withBytes { bytes in (0..<header.linkCount).map { header.link($0, in: bytes) } }
    }

    /// The object at the start of `buffer`.
    ///
    /// - Throws: ``StoreFailure/refused(_:)`` when `buffer` is not the blocks of one object, with room for
    ///   what a store adds after it, or holds one of the store's own types.
    public init(_ buffer: consuming Buffer) throws(StoreFailure) {
        let header = try Self.header(in: buffer)
        self.header = header
        digest = buffer.withBytes { SHA256.digest(of: $0.extracting(0..<header.objectByteCount)) }
        self.buffer = buffer
    }

    /// Takes the blocks out.
    consuming func takeBuffer() -> Buffer {
        buffer
    }

    /// What the first bytes of `buffer` say, when it is the blocks of one object of a client's.
    private static func header(in buffer: borrowing Buffer) throws(StoreFailure) -> ObjectHeader {
        let header: ObjectHeader

        do {
            header = try buffer.withBytes { bytes throws(ObjectError) in try ObjectHeader(in: bytes) }
        } catch {
            throw .refused(error)
        }

        guard header.blockCount == buffer.blockCount else {
            throw .refused(.damaged)
        }

        guard !header.schema.name.belongsToTheStore else {
            throw .refused(.wrongSchema)
        }

        return header
    }
}
