import _Concurrency

/// A store: objects one after another on a medium, an index of them in memory, and the root that says
/// which of them are the store's contents.
///
/// An appended object is on the medium but belongs to nothing until ``publish(root:)`` makes a root
/// that reaches it the current one. A loss of power, or the end of this log, leaves the last published
/// root with everything it reaches.
///
/// Its calls that write are `mutating`, so the owner makes them one at a time: that is what keeps an
/// append from landing between another's check of the room and its write.
public struct StoreLog<Medium: StoreMedium & ~Copyable>: ~Copyable, Sendable {
    /// Whether a publication failed half way, so that the medium may hold its root or the one before:
    /// this log takes nothing more, and opening the store again tells which.
    public private(set) var hasEnded = false

    /// What the store lies on.
    private let medium: Medium

    /// The superblock the medium holds as the current one.
    private var current: Superblock

    /// The first free block, which is past ``current``'s tail once something was appended.
    private var tail: Int

    /// Where each object lies.
    private var index: [Digest: StoreExtent]

    /// How many blocks are free.
    public var freeBlockCount: Int { current.blockCount - tail }

    /// How many commits were published since the store was formatted.
    public var commitCount: UInt64 { current.generation - Superblock.firstGeneration }

    /// How many objects the store holds, the ones no root reaches included.
    public var objectCount: Int { index.count }

    /// The digest of the current root.
    var root: Digest { current.root }

    /// How many roots were published, the empty one of the format included.
    var generation: UInt64 { current.generation }

    /// The store on `medium` whose superblock is `current` and whose objects lie where `index` says.
    private init(medium: consuming Medium, current: Superblock, index: [Digest: StoreExtent]) {
        self.medium = medium
        self.current = current
        self.index = index
        tail = current.tail
    }

    /// Opens the store on `medium`, and formats a blank medium first.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` and ``StoreFailure/unsupportedFormat`` for a medium that
    ///   may hold data it cannot read, which it leaves as it is; ``StoreFailure/notKept`` for one that
    ///   forgets; ``StoreFailure/tooSmall`` and ``StoreFailure/medium``.
    public static func open(_ medium: consuming Medium) async throws(StoreFailure) -> StoreLog {
        guard medium.blockCount >= StoreGeometry.minimumBlockCount else {
            throw .tooSmall
        }

        let superblock: Superblock

        if let current = try await currentSuperblock(on: medium) {
            // What the last life wrote may still be in the medium's cache alone. Nothing may be shown of
            // it that a loss of power could still take back.
            try await medium.flush()
            superblock = current
        } else {
            superblock = try await format(medium)
        }

        let index = try await index(of: superblock, on: medium)
        return StoreLog(medium: medium, current: superblock, index: index)
    }

    /// How many blocks the object of `digest` takes, what a buffer for it must hold; nil when the store
    /// has no such object.
    public func blockCount(of digest: Digest) -> Int? {
        index[digest]?.blockCount
    }

    /// Reads the object of `digest` into `buffer`, checks it against its digest, and gives the buffer
    /// back.
    ///
    /// - Precondition: `buffer` holds ``blockCount(of:)`` blocks.
    /// - Throws: ``StoreFailure/absent``, ``StoreFailure/medium``, and ``StoreFailure/damaged(block:)`` when
    ///   the medium gives other bytes than the ones it was given.
    public func read(_ digest: Digest, into buffer: consuming Medium.Buffer) async throws(StoreFailure)
        -> Medium.Buffer
    {
        guard let extent = index[digest] else {
            throw .absent
        }

        precondition(buffer.blockCount == extent.blockCount, "a buffer is not as large as the object read into it")
        let filled = try await medium.read(extent.block, into: buffer)

        guard filled.withBytes({ Self.object(at: 0, in: $0)?.digest }) == digest else {
            throw .damaged(block: extent.block)
        }

        return filled
    }

    /// Adds the object at the start of `buffer` to the store, unless it already holds it, and gives its
    /// digest and the buffer back.
    ///
    /// The bytes after the object are cleared, so that none of the giver's memory reaches the medium
    /// unseen.
    ///
    /// - Throws: ``StoreFailure/refused(_:)`` when `buffer` is not the blocks of one object,
    ///   ``StoreFailure/absent`` when the object links to one the store does not hold,
    ///   ``StoreFailure/full``, ``StoreFailure/medium`` and ``StoreFailure/ended``. After each the store
    ///   holds what it held.
    public mutating func append(
        _ buffer: consuming Medium.Buffer
    ) async throws(StoreFailure) -> AppendedObject<Medium.Buffer> {
        guard !hasEnded else {
            throw .ended
        }

        var buffer = buffer
        let blockCount = buffer.blockCount
        let found = buffer.withBytes { Self.object(at: 0, in: $0) }

        guard let found, found.header.blockCount == blockCount else {
            throw .refused(.damaged)
        }

        if index[found.digest] != nil {
            return AppendedObject(digest: found.digest, buffer: buffer)
        }

        guard buffer.withBytes({ Self.linksAreHeld(of: found.header, at: 0, in: $0, by: index) }) else {
            throw .absent
        }

        guard blockCount <= freeBlockCount else {
            throw .full
        }

        buffer.withMutableBytes { $0.clear(found.header.objectByteCount..<$0.count) }
        let written = try await medium.write(buffer, at: tail)
        index[found.digest] = StoreExtent(block: tail, blockCount: blockCount)
        tail += blockCount
        return AppendedObject(digest: found.digest, buffer: written)
    }

    /// Makes the object of `root` the store's current root, durably, with every object appended so far.
    ///
    /// - Throws: ``StoreFailure/absent`` when the store has no such object, and nothing was changed. Any
    ///   other failure ends this log: the medium may hold the new root or the old one.
    mutating func publish(root: Digest) async throws(StoreFailure) {
        guard !hasEnded else {
            throw .ended
        }

        guard index[root] != nil else {
            throw .absent
        }

        let next = Superblock(
            generation: current.generation + 1, blockCount: current.blockCount, tail: tail, root: root)

        // Until the last flush is answered nobody knows which root the medium holds: an error on the way,
        // or a cancelled task, leaves the log ended.
        hasEnded = true

        // Everything the new root reaches is durable before anything says that it is the root.
        try await medium.flush()
        try await Self.write(next, to: medium)
        try await medium.flush()

        current = next
        hasEnded = false
    }

    // MARK: - Values

    /// Adds the object that holds `value`, and returns its digest.
    ///
    /// - Throws: What ``append(_:)`` throws.
    mutating func append<Value: StoredValue>(_ value: Value) async throws(StoreFailure) -> Digest {
        let contents = try Self.contents(of: value)
        var buffer = try medium.makeBuffer(blockCount: contents.header.blockCount)
        buffer.withMutableBytes { contents.store(into: &$0) }
        return try await append(buffer).digest
    }

    /// The value in the object of `digest`.
    ///
    /// - Throws: What ``read(_:into:)`` throws, and ``StoreFailure/refused(_:)`` when the object holds no
    ///   `Value`.
    func value<Value: StoredValue>(
        of digest: Digest,
        as type: Value.Type = Value.self
    ) async throws(StoreFailure) -> Value {
        guard let blockCount = blockCount(of: digest) else {
            throw .absent
        }

        let buffer = try await read(digest, into: try medium.makeBuffer(blockCount: blockCount))

        do {
            return try buffer.withBytes { bytes throws(ObjectError) in
                try ObjectContents(in: bytes).decoded(as: type)
            }
        } catch {
            throw .refused(error)
        }
    }

    // MARK: - Opening

    /// The newest superblock on `medium`; nil when the medium is blank, or its first format was cut
    /// short, so that it holds nothing.
    private static func currentSuperblock(on medium: borrowing Medium) async throws(StoreFailure) -> Superblock? {
        var readings: [Superblock.Reading] = []
        var restIsZero = true

        for block in 0..<StoreGeometry.superblockCount {
            let buffer = try await medium.read(block, into: try medium.makeBuffer(blockCount: 1))
            readings.append(buffer.withBytes { Superblock.reading($0, ofBlock: block) })
            restIsZero = restIsZero && buffer.withBytes { $0.extracting(Superblock.byteCount...).isZero }
        }

        var newest: Superblock?

        for reading in readings {
            if case .unsupported = reading {
                throw .unsupportedFormat
            }

            if case .whole(let superblock) = reading, superblock.generation > newest?.generation ?? 0 {
                newest = superblock
            }
        }

        if let newest {
            guard newest.blockCount <= medium.blockCount else {
                throw .damaged(block: newest.block)
            }

            return newest
        }

        // A format writes its one superblock into the block of the first generation, and the other block
        // stays blank until a commit that followed it.
        let firstBlock = Int(Superblock.firstGeneration) % StoreGeometry.superblockCount

        for block in readings.indices where readings[block] != .blank {
            guard block == firstBlock, restIsZero else {
                throw .damaged(block: block)
            }
        }

        return nil
    }

    /// Writes an empty store to `medium`, and returns its superblock.
    private static func format(_ medium: borrowing Medium) async throws(StoreFailure) -> Superblock {
        let contents = try Self.contents(of: StoreRoot())
        var buffer = try medium.makeBuffer(blockCount: contents.header.blockCount)
        buffer.withMutableBytes { contents.store(into: &$0) }

        let digest = buffer.withBytes { SHA256.digest(of: $0.extracting(0..<contents.header.objectByteCount)) }
        let first = StoreGeometry.superblockCount
        let superblock = Superblock(
            generation: Superblock.firstGeneration,
            blockCount: min(medium.blockCount, StoreGeometry.maximumBlockCount),
            tail: first + contents.header.blockCount,
            root: digest
        )

        _ = try await medium.write(buffer, at: first)
        try await medium.flush()
        try await write(superblock, to: medium)
        try await medium.flush()

        // A medium that forgets what it is given answers as one that does not.
        guard try await currentSuperblock(on: medium) == superblock else {
            throw .notKept
        }

        return superblock
    }

    /// Reads every object before the tail of `superblock`, checks it and its links, and returns where
    /// each lies.
    private static func index(
        of superblock: Superblock,
        on medium: borrowing Medium
    ) async throws(StoreFailure) -> [Digest: StoreExtent] {
        var index: [Digest: StoreExtent] = [:]
        var block = StoreGeometry.superblockCount

        // The most objects the store can come to hold, so that the index never grows while it is used.
        index.reserveCapacity(superblock.blockCount - StoreGeometry.superblockCount)

        while block < superblock.tail {
            let blockCount = min(StoreGeometry.maximumObjectBlockCount, superblock.tail - block)
            let buffer = try await medium.read(block, into: try medium.makeBuffer(blockCount: blockCount))
            let indexed = buffer.withBytes { Self.addObjects(in: $0, from: block, to: &index) }

            // Any whole object fits the blocks read, so a read that finds none found damage.
            guard indexed > 0 else {
                throw .damaged(block: block)
            }

            block += indexed
        }

        guard index[superblock.root] != nil else {
            throw .damaged(block: superblock.block)
        }

        return index
    }

    /// Adds each whole object of `bytes`, which start at the store's block `block`, to `index`, and
    /// returns how many blocks they take. It stops at the first that is not whole, or is no object.
    private static func addObjects(
        in bytes: Span<UInt8>,
        from block: Int,
        to index: inout [Digest: StoreExtent]
    ) -> Int {
        var blockCount = 0

        while blockCount * StoreGeometry.blockByteCount < bytes.count {
            let offset = blockCount * StoreGeometry.blockByteCount

            guard let found = object(at: offset, in: bytes),
                linksAreHeld(of: found.header, at: offset, in: bytes, by: index)
            else {
                break
            }

            index[found.digest] = StoreExtent(block: block + blockCount, blockCount: found.header.blockCount)
            blockCount += found.header.blockCount
        }

        return blockCount
    }

    // MARK: - Objects and superblocks

    /// The object that starts at `offset` in `bytes`, and its digest; nil when there is none, or it goes
    /// on past their end.
    private static func object(at offset: Int, in bytes: Span<UInt8>) -> (header: ObjectHeader, digest: Digest)? {
        guard let header = try? ObjectHeader(in: bytes, at: offset), header.objectByteCount <= bytes.count - offset
        else {
            return nil
        }

        return (header, SHA256.digest(of: bytes.extracting(offset..<offset + header.objectByteCount)))
    }

    /// Whether `index` has every object that the one of `header`, at `offset` in `bytes`, links to.
    private static func linksAreHeld(
        of header: ObjectHeader,
        at offset: Int,
        in bytes: Span<UInt8>,
        by index: [Digest: StoreExtent]
    ) -> Bool {
        let object = bytes.extracting(offset..<offset + header.objectByteCount)

        for link in 0..<header.linkCount where index[header.link(link, in: object)] == nil {
            return false
        }

        return true
    }

    /// The object that holds `value`, one of the store's own.
    private static func contents<Value: StoredValue>(of value: Value) throws(StoreFailure) -> ObjectContents {
        do {
            return try ObjectContents(encoding: value)
        } catch {
            throw .refused(error)
        }
    }

    /// Writes `superblock` to its block of `medium`, over the one before the last.
    private static func write(_ superblock: Superblock, to medium: borrowing Medium) async throws(StoreFailure) {
        var buffer = try medium.makeBuffer(blockCount: 1)
        buffer.withMutableBytes { superblock.store(into: &$0) }
        _ = try await medium.write(buffer, at: superblock.block)
    }
}
