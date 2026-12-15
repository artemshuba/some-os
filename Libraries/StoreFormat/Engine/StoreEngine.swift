import _Concurrency

/// A store on a medium of any size: collections of named values, every revision of them a tree that
/// shares with the others what did not change.
///
/// What is written belongs to nothing until a publication reaches it, and a publication is whole or not
/// there: first everything new is durable, then the two blocks that say so. A loss of power, or the end
/// of this engine, leaves the last one.
///
/// Nothing is ever written over that the current publication or the one before it reaches, and no block
/// becomes free here: that takes a walk over everything reached.
///
/// Its calls that write are `mutating`, so the owner makes them one at a time.
struct StoreEngine<Medium: StoreMedium & ~Copyable>: ~Copyable, Sendable {
    /// How many zones may have blocks taken in them before their maps are published, which lets them go
    /// from memory.
    private static var maximumChangedZoneCount: Int { 8 }

    /// How many copies a node has.
    private static var copyCount: Int { 2 }

    /// Whether a publication failed half way, so that the medium may hold it or the one before: this
    /// engine takes nothing more, and opening the store again tells which.
    private(set) var hasEnded = false

    /// The current publication.
    private(set) var current: Publication

    /// The store's objects and free blocks.
    private(set) var space: ObjectSpace<Medium>

    /// How many more blocks clients' values and commits may take.
    var ordinaryFreeBlockCount: Int {
        max(0, space.blocks.freeBlockCount - space.layout.workingReserve - StoreLayout.emergencyReserve)
    }

    /// The histories of all collections that keep one.
    private var histories: StoredTree<CollectionHistoryRow> { StoredTree(root: current.histories) }

    /// The store that was `opened`.
    private init(_ opened: consuming StoreOpening<Medium>.Opened) {
        current = opened.current
        space = opened.space
    }

    /// Opens the store on `medium`, or makes one when `provision` allows it and the extent bears the mark
    /// of a new one. Second copies lie half the store away, unless `keepsCopiesTogether`.
    ///
    /// - Throws: ``StoreFailure/notProvisioned``, ``StoreFailure/unsupportedFormat``,
    ///   ``StoreFailure/otherExtent(blockCount:)`` and ``StoreFailure/damaged(block:)`` for a medium that
    ///   may hold data, which is left as it is; ``StoreFailure/notKept`` for one that forgets;
    ///   ``StoreFailure/tooSmall`` and ``StoreFailure/medium``.
    static func open(
        _ medium: consuming Medium,
        provision: StoreProvision = .existing,
        keepsCopiesTogether: Bool = false
    ) async throws(StoreFailure) -> StoreEngine {
        StoreEngine(
            try await StoreOpening.open(medium, provision: provision, keepsCopiesTogether: keepsCopiesTogether))
    }

    // MARK: - Reading

    /// The collection `name` as the current state has it, or as `state` does; nil when nothing was ever
    /// committed to it.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` and ``StoreFailure/medium``, as all that read do.
    func head(of name: StoreName, in state: UserState? = nil) async throws(StoreFailure) -> CollectionRow? {
        try await space.headsRoot((state ?? current.state).heads).collections.row(name, in: space)
    }

    /// Revision `revision` of the collection `name`; nil for revision 0, the empty one before its first
    /// commit.
    ///
    /// - Throws: ``StoreFailure/noSuchRevision`` when the collection did not come to it, or does not keep
    ///   it any more.
    func revision(_ revision: UInt64, of name: StoreName) async throws(StoreFailure) -> HistoryRow? {
        guard revision > 0 else {
            return nil
        }

        if let head = try await head(of: name), head.revision == revision {
            return head.asHistory
        }

        guard let found = try await history(of: name).row(revision, in: space) else {
            throw .noSuchRevision
        }

        return found
    }

    /// The newest revision of the collection `name` before `revision`; nil when none is kept.
    func revision(before revision: UInt64, of name: StoreName) async throws(StoreFailure) -> UInt64? {
        guard let head = try await head(of: name) else {
            return nil
        }

        return head.revision < revision
            ? head.revision : try await history(of: name).lastRow(before: revision, in: space)?.key
    }

    /// The older revisions of the collection `name` that are kept.
    func history(of name: StoreName) async throws(StoreFailure) -> StoredTree<HistoryRow> {
        StoredTree(root: try await histories.row(name, in: space)?.revisions)
    }

    /// Reads the value that `link` names into `buffer`, checks it, and gives the buffer back.
    ///
    /// - Precondition: `buffer` holds as many blocks as `link` says.
    func read(_ link: StoredLink, into buffer: consuming Medium.Buffer) async throws(StoreFailure) -> Medium.Buffer {
        try await space.read(link, into: buffer)
    }

    // MARK: - Writing

    /// Writes the client's object at the start of `buffer`, unless it is among `known`, and gives its
    /// link and the buffer back.
    ///
    /// `known` is what its writer was shown, with the places: a link to anything else is refused, and an
    /// equal object elsewhere in the store is not looked for. The bytes after the object are cleared,
    /// so that none of the writer's memory reaches the medium, and no address reaches the writer.
    ///
    /// - Throws: ``StoreFailure/refused(_:)`` when `buffer` is not the blocks of one object with its seal,
    ///   or holds one of the store's own types; ``StoreFailure/absent`` when the object links to one that
    ///   is not known; ``StoreFailure/full``, ``StoreFailure/medium`` and ``StoreFailure/ended``.
    mutating func put(
        _ buffer: consuming Medium.Buffer,
        knowing known: [Digest: LocationPair]
    ) async throws(StoreFailure) -> StoredObject<Medium.Buffer> {
        guard !hasEnded else {
            throw .ended
        }

        let (header, digest) = try Self.object(in: buffer)

        if let places = known[digest] {
            buffer.withMutableBytes { $0.clear(header.objectByteCount..<$0.count) }
            return StoredObject(link: StoredLink(digest: digest, places: places), buffer: buffer)
        }

        var links: [LocationPair] = []

        for index in 0..<header.linkCount {
            guard let places = known[buffer.withBytes({ header.link(index, in: $0) })] else {
                throw .absent
            }

            links.append(places)
        }

        guard buffer.blockCount <= ordinaryFreeBlockCount else {
            throw .full
        }

        if space.blocks.changedZoneCount >= Self.maximumChangedZoneCount {
            try await checkpoint()
        }

        return try await space.write(buffer, header: header, digest: digest, links: links)
    }

    /// Makes `entries` with `edits` the next revision of the collection `name`, durably, and returns it.
    ///
    /// `entries` are the newest revision's, or an older one's to go back to; `edits` are in the order of
    /// their names, one for each. The revision that was the newest goes into the history, when the
    /// collection keeps one: `keepsHistory` says so at its first commit, and must say the same ever after.
    ///
    /// - Throws: ``StoreFailure/full``, ``StoreFailure/otherPolicy`` and ``StoreFailure/ended``, and what
    ///   reading throws, all of which leave the collection as it was. When ``hasEnded`` is true after a
    ///   failure, the commit may have been done or not.
    mutating func commit(
        _ edits: [TreeEdit<EntryRow>],
        onto entries: StoredLink?,
        of name: StoreName,
        keepsHistory: Bool = true
    ) async throws(StoreFailure) -> CollectionRow {
        guard !hasEnded else {
            throw .ended
        }

        let root = try await space.headsRoot(current.state.heads)
        let before = try await root.collections.row(name, in: space)

        guard before.map({ $0.keepsHistory == keepsHistory }) ?? true else {
            throw .otherPolicy
        }

        guard before != nil || root.collectionCount < HeadsRoot.maximumCollectionCount else {
            throw .refused(.tooManyLinks)
        }

        let tree = StoredTree<EntryRow>(root: entries)
        let older = keepsHistory ? try await history(of: name) : StoredTree(root: nil)
        let aging: [TreeEdit<HistoryRow>] = keepsHistory ? before.map { [.put($0.asHistory)] } ?? [] : []

        // The rows' keys alone decide how many nodes change, so they need no links yet.
        let nodeCount =
            try await tree.nodeCount(toApply: edits, in: space)
            + older.nodeCount(toApply: aging, in: space)
            + root.collections.nodeCount(toApply: [.put(row(name, after: before, keepsHistory, nil))], in: space)
            + histories.nodeCount(toApply: historyEdits(name, keepsHistory, older), in: space) + 1

        guard nodeCount * StoreEngine.copyCount <= ordinaryFreeBlockCount else {
            throw .full
        }

        let committed = row(name, after: before, keepsHistory, try await tree.applying(edits, in: &space).root)
        let aged = try await older.applying(aging, in: &space)
        let collections = try await root.collections.applying([.put(committed)], in: &space)
        let histories = try await histories.applying(historyEdits(name, keepsHistory, aged), in: &space)
        let heads = HeadsRoot(
            collectionCount: root.collectionCount + (before == nil ? 1 : 0), collections: collections)

        try await publish(heads: try await space.place(heads.encoded()), histories: histories.root)
        return committed
    }

    /// Lets revisions `revisions` of the collection `name`, in their order, go from its history. What
    /// still has one open keeps it.
    ///
    /// - Throws: What ``commit(_:onto:of:keepsHistory:)`` throws.
    mutating func removeRevisions(_ revisions: [UInt64], of name: StoreName) async throws(StoreFailure) {
        guard !hasEnded else {
            throw .ended
        }

        let older = try await history(of: name)
        let edits = revisions.map { TreeEdit<HistoryRow>.remove($0) }
        let nodeCount =
            try await older.nodeCount(toApply: edits, in: space)
            + histories.nodeCount(toApply: historyEdits(name, true, older), in: space)

        // Making room may use the working reserve.
        guard
            nodeCount * StoreEngine.copyCount <= space.blocks.freeBlockCount - StoreLayout.emergencyReserve
        else {
            throw .full
        }

        let left = try await older.applying(edits, in: &space)

        guard left != older else {
            return
        }

        let histories = try await histories.applying(historyEdits(name, true, left), in: &space)
        try await publish(heads: nil, histories: histories.root)
    }

    /// Publishes the same state again with the blocks taken since, durably: the current publication and
    /// the one before it then reach the same.
    ///
    /// - Throws: ``StoreFailure/medium`` and ``StoreFailure/ended``.
    mutating func checkpoint() async throws(StoreFailure) {
        guard !hasEnded else {
            throw .ended
        }

        try await publish(heads: nil, histories: current.histories)
    }

    /// Makes `heads` the root of a new state, or keeps the current one when it is nil, with `histories`,
    /// durably, with every object written so far.
    ///
    /// - Throws: ``StoreFailure/medium``, after which the medium may hold the new publication or the old
    ///   one.
    private mutating func publish(heads: StoredLink?, histories: StoredLink?) async throws(StoreFailure) {
        // Until the last flush is answered nobody knows which publication the medium holds: an error on
        // the way, or a cancelled task, leaves the engine ended.
        hasEnded = true
        let generation = current.generation + 1
        let map = try await space.blocks.write(to: space.medium)

        let next = Publication(
            generation: generation, blockCount: current.blockCount, freeBlockCount: space.blocks.freeBlockCount,
            sweptFreeBlockCount: current.sweptFreeBlockCount, map: map, predecessor: current.checksum,
            state: heads.map { UserState(generation: generation, heads: $0) } ?? current.state,
            previousState: heads == nil ? current.previousState : current.state, histories: histories)

        // Everything the new publication reaches is durable before anything says that it is current.
        try await space.medium.flush()
        try await space.write(next)
        try await space.medium.flush()

        space.blocks.settle(map)
        current = next
        hasEnded = false
    }

    // MARK: - Rows and objects

    /// The collection `name` at the revision after `before`, as the next publication makes it.
    private func row(
        _ name: StoreName,
        after before: CollectionRow?,
        _ keepsHistory: Bool,
        _ entries: StoredLink?
    ) -> CollectionRow {
        CollectionRow(
            name: name, revision: (before?.revision ?? 0) + 1, generation: current.generation + 1,
            keepsHistory: keepsHistory, entries: entries)
    }

    /// What makes `older` the history of the collection `name`; nothing when it keeps none.
    private func historyEdits(
        _ name: StoreName,
        _ keepsHistory: Bool,
        _ older: StoredTree<HistoryRow>
    ) -> [TreeEdit<CollectionHistoryRow>] {
        keepsHistory ? [.put(CollectionHistoryRow(name: name, revisions: older.root))] : []
    }

    /// The header and the digest of the client's object in `buffer`.
    private static func object(
        in buffer: borrowing Medium.Buffer
    ) throws(StoreFailure) -> (header: ObjectHeader, digest: Digest) {
        let header: ObjectHeader

        do {
            header = try buffer.withBytes { bytes throws(ObjectError) in try ObjectHeader(in: bytes) }
        } catch {
            throw .refused(error)
        }

        guard ObjectSeal.blockCount(for: header) == buffer.blockCount else {
            throw .refused(.damaged)
        }

        guard !header.schema.name.belongsToTheStore else {
            throw .refused(.wrongSchema)
        }

        return (header, buffer.withBytes { SHA256.digest(of: $0.extracting(0..<header.objectByteCount)) })
    }
}
