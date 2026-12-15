import _Concurrency

/// The objects of a store: reading one by its link, and writing a new one where there is room.
///
/// What is written belongs to nothing until a publication reaches it.
struct ObjectSpace<Medium: StoreMedium & ~Copyable>: ~Copyable, Sendable {
    /// What the store lies on.
    let medium: Medium

    /// Where everything lies on it.
    let layout: StoreLayout

    /// Which blocks are free.
    var blocks: BlockMap

    /// What the walk under way knows of each block; nil when there is none, or when its marks were lost and
    /// it can free nothing any more.
    ///
    /// Every block taken while there are marks is marked before anything is written to it. So a walk spares
    /// what was stored after it began, and has no need to find it.
    var marks: BlockMarks?

    /// The objects on `medium`, laid out as `layout` says, with the free blocks `blocks`.
    init(medium: consuming Medium, layout: StoreLayout, blocks: BlockMap) {
        self.medium = medium
        self.layout = layout
        self.blocks = blocks
    }

    // MARK: - The store's own objects

    /// The store's own object that `link` names, from its first copy or else its second.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` when neither is the object, and
    ///   ``StoreFailure/medium``.
    func object(of link: StoredLink) async throws(StoreFailure) -> StoreObject {
        try await Self.object(of: link, on: medium, layout)
    }

    /// The store's own object that `link` names on `medium`, laid out as `layout` says.
    ///
    /// - Throws: What ``object(of:)`` throws.
    static func object(
        of link: StoredLink,
        on medium: borrowing Medium,
        _ layout: StoreLayout
    ) async throws(StoreFailure) -> StoreObject {
        let primary = link.places.primary

        // Nothing under a node or a root is checked against more than its own block before this.
        guard let mirror = link.places.mirror, primary.blockCount == 1, !primary.isFragmented,
            layout.holds(link.places)
        else {
            throw .damaged(block: primary.block)
        }

        let copies = BlockPair(primary: primary.block, mirror: mirror.block)
        let buffer = try await medium.readCopy(at: copies) { ObjectSeal.header(of: link, in: $0) != nil }

        do {
            return try buffer.withBytes { bytes throws(ObjectError) in
                try StoreObject(try ObjectHeader(in: bytes), in: bytes)
            }
        } catch {
            throw .damaged(block: primary.block)
        }
    }

    /// Writes `object` to two free blocks, and returns the link to it.
    ///
    /// - Throws: ``StoreFailure/full(needing:)`` and what reading a map or writing throws. The blocks taken stay
    ///   taken.
    mutating func place(_ object: StoreObject) async throws(StoreFailure) -> StoredLink {
        try await write(object, at: try await takePair())
    }

    /// Writes `object` to the blocks `copies`, which the caller took, and returns the link to it.
    ///
    /// - Throws: ``StoreFailure/medium``.
    func write(_ object: StoreObject, at copies: BlockPair) async throws(StoreFailure) -> StoredLink {
        let contents: ObjectContents

        do {
            contents = try object.contents()
        } catch {
            throw .refused(error)
        }

        let hasLinks = !object.links.isEmpty
        let places = LocationPair(
            primary: Locator(block: copies.primary, blockCount: 1, hasLinks: hasLinks),
            mirror: Locator(block: copies.mirror, blockCount: 1, hasLinks: hasLinks))
        var buffer = try medium.makeBuffer(blockCount: 1)

        let digest = buffer.withMutableBytes { bytes in
            contents.store(into: &bytes)
            ObjectSeal.store(places, links: object.links.map { $0.places }, after: contents.header, into: &bytes)
            return SHA256.digest(of: bytes.span.extracting(0..<contents.header.objectByteCount))
        }

        try await medium.writeCopies(buffer, at: copies)
        return StoredLink(digest: digest, places: places)
    }

    // MARK: - Clients' objects

    /// Reads the client's object that `link` names into `buffer`, checks it, and gives the buffer back
    /// with nothing in it after the object, and the object's links.
    ///
    /// - Precondition: `buffer` holds as many blocks as the object takes.
    /// - Throws: ``StoreFailure/damaged(block:)`` when the blocks hold something else, and
    ///   ``StoreFailure/medium``.
    func read(_ link: StoredLink, into buffer: consuming Medium.Buffer) async throws(StoreFailure) -> ReadObject<
        Medium.Buffer
    > {
        let primary = link.places.primary
        precondition(buffer.blockCount == primary.blockCount, "a buffer is not as large as the object read into it")
        var filled = try await medium.read(try await runs(of: link), into: buffer)

        guard let header = filled.withBytes({ ObjectSeal.header(of: link, in: $0) }) else {
            throw .damaged(block: primary.block)
        }

        let links: [StoredLink]

        do {
            links = try filled.withBytes { bytes throws(ObjectError) in try ObjectSeal.links(of: header, in: bytes) }
        } catch {
            throw .damaged(block: primary.block)
        }

        filled.withMutableBytes { $0.clear(header.objectByteCount..<$0.count) }
        return ReadObject(in: filled, links: links)
    }

    /// The runs of blocks that the object `link` names lies in, once, in the order of its bytes: one, or the
    /// pieces that its descriptor lists, read from its first copy or else its second.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` when neither copy is its descriptor, or a block lies where no
    ///   object does, and ``StoreFailure/medium``.
    func runs(of link: StoredLink) async throws(StoreFailure) -> [Range<Int>] {
        let primary = link.places.primary

        guard layout.holds(link.places) else {
            throw .damaged(block: primary.block)
        }

        guard primary.isFragmented else {
            return [primary.blocks]
        }

        guard let mirror = link.places.mirror else {
            throw .damaged(block: primary.block)
        }

        var runs: [Range<Int>] = []

        _ = try await medium.readCopy(at: BlockPair(primary: primary.block, mirror: mirror.block)) { bytes in
            runs = FragmentDescriptor(of: link, in: bytes)?.runs.map { $0.blocks } ?? []
            return !runs.isEmpty
        }

        guard runs.allSatisfy({ layout.pool.contains($0) }) else {
            throw .damaged(block: primary.block)
        }

        return runs
    }

    /// Writes the object of `header` and `digest` in `buffer` to free blocks, with the places of its links, and
    /// gives the link to it and the buffer back, with nothing in it after the object. It lies in one run, or
    /// where none so long was found, in pieces.
    ///
    /// - Precondition: `buffer` holds as many blocks as the object takes.
    /// - Throws: ``StoreFailure/full(needing:)`` when fewer than `reserve` blocks would be left free, and nothing
    ///   was taken then; and what reading a map or writing throws, after which what was taken stays taken.
    mutating func write(
        _ buffer: consuming Medium.Buffer,
        header: ObjectHeader,
        digest: Digest,
        links: [LocationPair],
        leaving reserve: Int
    ) async throws(StoreFailure) -> StoredObject<Medium.Buffer> {
        let blockCount = buffer.blockCount
        let runs = try await blocks.takeRuns(of: blockCount, leaving: reserve, on: medium)

        for run in runs {
            await protect(run)
        }

        // Of several runs, the object's place is the list of them.
        let list = runs.count > 1 ? try await takePair() : nil
        let places = Self.places(of: blockCount, at: runs[0], list, hasLinks: !links.isEmpty)
        let link = StoredLink(digest: digest, places: places)

        var buffer = buffer
        buffer.withMutableBytes { ObjectSeal.store(places, links: links, after: header, into: &$0) }
        var written = try await medium.write(buffer, at: runs)
        written.withMutableBytes { $0.clear(header.objectByteCount..<$0.count) }

        if let list {
            try await writeDescriptor(of: link, in: runs, at: list)
        }

        return StoredObject(link: link, buffer: written)
    }

    /// The places of an object of `blockCount` blocks in the run `run`, or in pieces whose list is at `list`.
    private static func places(
        of blockCount: Int,
        at run: Range<Int>,
        _ list: BlockPair?,
        hasLinks: Bool
    ) -> LocationPair {
        guard let list else {
            return LocationPair(primary: Locator(block: run.lowerBound, blockCount: blockCount, hasLinks: hasLinks))
        }

        return LocationPair(
            primary: Locator(block: list.primary, blockCount: blockCount, hasLinks: hasLinks, isFragmented: true),
            mirror: Locator(block: list.mirror, blockCount: blockCount, hasLinks: hasLinks, isFragmented: true))
    }

    /// Writes to `copies` that the object `link` names lies in `runs`.
    ///
    /// - Throws: ``StoreFailure/medium``.
    private func writeDescriptor(
        of link: StoredLink,
        in runs: [Range<Int>],
        at copies: BlockPair
    ) async throws(StoreFailure) {
        let pieces = runs.map { Locator(block: $0.lowerBound, blockCount: $0.count, hasLinks: false) }

        guard let descriptor = FragmentDescriptor(object: link, runs: pieces) else {
            preconditionFailure("the blocks taken for an object are no pieces of it")
        }

        var buffer = try medium.makeBuffer(blockCount: 1)
        buffer.withMutableBytes { descriptor.store(into: &$0) }
        try await medium.writeCopies(buffer, at: copies)
    }

    // MARK: - Free blocks

    /// Takes two free blocks for the copies of one, which the walk under way then spares.
    ///
    /// - Throws: What ``BlockMap/takeBlock(for:on:)`` throws.
    private mutating func takePair() async throws(StoreFailure) -> BlockPair {
        let primary = try await blocks.takeBlock(for: .primary, on: medium)
        await protect(primary..<primary + 1)
        let mirror = try await blocks.takeBlock(for: .mirror, on: medium)
        await protect(mirror..<mirror + 1)
        return BlockPair(primary: primary, mirror: mirror)
    }

    /// Has the walk under way spare `run`, which was just taken.
    private mutating func protect(_ run: Range<Int>) async {
        do throws(StoreFailure) {
            try await marks?.set(.protected, for: run, on: medium)
        } catch {
            // What is stored now has its blocks. It is the walk that cannot go on.
            marks = nil
        }
    }
}
