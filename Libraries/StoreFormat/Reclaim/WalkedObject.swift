import _Concurrency

/// What a walk needs of an object: what it is, and what it links to.
struct WalkedObject: Sendable {
    /// Its name, and where it lies.
    let link: StoredLink

    /// What it is.
    let kind: ObjectKind

    /// Whether it is a node of a tree with nothing under it but rows.
    let isLeaf: Bool

    /// Its links, in their order.
    let links: [StoredLink]

    /// The object that `bytes`, its whole blocks, hold, once its name, its places and its seal were found
    /// to be the ones `link` says; nil when they are not, or no store has such an object.
    init?(_ link: StoredLink, in bytes: Span<UInt8>) {
        guard let header = ObjectSeal.header(of: link, in: bytes), let kind = ObjectKind(of: header.schema),
            let links = try? ObjectSeal.links(of: header, in: bytes), kind != .chunk || links.isEmpty
        else {
            return nil
        }

        self.link = link
        self.kind = kind
        self.links = links

        // A node's payload starts with how many levels lie under it.
        isLeaf = kind.isNode && bytes.littleEndian(at: header.payloadOffset, as: UInt16.self) == 0
    }
}

/// Reading what a walk needs of an object.
extension ObjectSpace where Medium: ~Copyable {
    /// The object that `link` names, from its second copy when the first is not whole.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` and ``StoreFailure/medium``.
    func walkedObject(of link: StoredLink) async throws(StoreFailure) -> WalkedObject {
        let primary = link.places.primary

        var object: WalkedObject?

        if let mirror = link.places.mirror, !primary.isFragmented {
            guard layout.holds(link.places), primary.blockCount == 1 else {
                throw .damaged(block: primary.block)
            }

            _ = try await medium.readCopy(at: BlockPair(primary: primary.block, mirror: mirror.block)) { bytes in
                object = WalkedObject(link, in: bytes)
                return object != nil
            }
        } else {
            let runs = try await runs(of: link)
            let buffer = try await medium.read(runs, into: try medium.makeBuffer(blockCount: primary.blockCount))
            object = buffer.withBytes { WalkedObject(link, in: $0) }
        }

        guard let object else {
            throw .damaged(block: primary.block)
        }

        return object
    }

    /// The object whose first copy, or the first list of its pieces, starts at `block`, which the same walk
    /// read before and found to be what its parent says. Its seal then says that these are still the same
    /// bytes.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` when no object starts there that says so itself, and
    ///   ``StoreFailure/medium``.
    func walkedObject(at block: Int) async throws(StoreFailure) -> WalkedObject {
        let first = try await medium.read(block, into: try medium.makeBuffer(blockCount: 1))

        if let link = first.withBytes({ FragmentDescriptor.object(in: $0) }), link.places.primary.block == block {
            return try await walkedObject(of: link)
        }

        guard let header = first.withBytes({ try? ObjectHeader(in: $0) }),
            layout.pool.contains(block..<block + header.blockCount)
        else {
            throw .damaged(block: block)
        }

        let buffer =
            header.blockCount == 1
            ? first : try await medium.read(block, into: try medium.makeBuffer(blockCount: header.blockCount))

        let object: WalkedObject? = buffer.withBytes { bytes in
            guard let places = LocationPair(in: bytes, at: bytes.count - ObjectSeal.byteCount),
                places.primary.block == block
            else {
                return nil
            }

            let digest = SHA256.digest(of: bytes.extracting(0..<header.objectByteCount))
            return WalkedObject(StoredLink(digest: digest, places: places), in: bytes)
        }

        guard let object else {
            throw .damaged(block: block)
        }

        return object
    }
}
