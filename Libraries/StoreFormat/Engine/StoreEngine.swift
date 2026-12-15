import _Concurrency

/// A store on a medium of any size: collections of named values, every revision of them a tree that
/// shares with the others what did not change.
///
/// What is written belongs to nothing until a publication reaches it, and a publication is whole or not
/// there: first everything new is durable, then the two blocks that say so. A loss of power, or the end
/// of this engine, leaves the last one.
///
/// Nothing is ever written over that the current publication or the one before it reaches. A block becomes
/// free only by a cycle that walks over everything reached, some at a time beside the commits:
/// ``startReclaiming(_:)``.
///
/// Its calls that write are `mutating`, so the owner makes them one at a time.
public struct StoreEngine<Medium: StoreMedium & ~Copyable>: ~Copyable, Sendable {
    /// How many zones may have blocks taken in them before their maps are published, which lets them go
    /// from memory.
    private static var maximumChangedZoneCount: Int { 8 }

    /// How many copies a node has.
    private static var copyCount: Int { 2 }

    /// Whether a publication failed half way, so that the medium may hold it or the one before: this
    /// engine takes nothing more, and opening the store again tells which.
    public private(set) var hasEnded = false

    /// The current publication.
    private(set) var current: Publication

    /// The publication before it; nil when the store was just made.
    private(set) var previous: Publication?

    /// The store's objects and free blocks.
    var space: ObjectSpace<Medium>

    /// What the open sessions still lead to.
    var pins = Pins()

    /// The cycle under way that makes room; nil when there is none.
    var cycle: ReclaimCycle?

    /// How many walks began since the store was opened.
    var walkCount: UInt64 = 0

    /// How many blocks the store has.
    public var blockCount: Int { current.blockCount }

    /// How many times the store was published: once when it was made, then at each commit, and whenever
    /// its maps had to be.
    public var publicationCount: UInt64 { current.generation }

    /// How many blocks are free, the ones kept for making room among them.
    public var freeBlockCount: Int { space.blocks.freeBlockCount }

    /// How many blocks objects can lie in: no more are ever free.
    public var poolBlockCount: Int { space.layout.pool.count }

    /// How many more blocks clients' values and commits may take.
    public var ordinaryFreeBlockCount: Int {
        max(0, freeBlockCount - space.layout.workingReserve - StoreLayout.emergencyReserve)
    }

    /// The histories of all collections that keep one.
    private var histories: StoredTree<CollectionHistoryRow> { StoredTree(root: current.histories) }

    /// The store that was `opened`.
    private init(_ opened: consuming StoreOpening<Medium>.Opened) {
        current = opened.current
        previous = opened.previous
        space = opened.space
    }

    /// Opens the store on `medium`, or makes one when `provision` allows it and the extent bears the mark
    /// of a new one. Second copies lie half the store away, unless `keepsCopiesTogether`.
    ///
    /// - Throws: ``StoreFailure/notProvisioned``, ``StoreFailure/unsupportedFormat``,
    ///   ``StoreFailure/otherExtent(blockCount:)`` and ``StoreFailure/damaged(block:)`` for a medium that
    ///   may hold data, which is left as it is; ``StoreFailure/notKept`` for one that forgets;
    ///   ``StoreFailure/tooSmall`` and ``StoreFailure/medium``.
    public static func open(
        _ medium: consuming Medium,
        provision: StoreProvision = .existing,
        keepsCopiesTogether: Bool = false
    ) async throws(StoreFailure) -> StoreEngine {
        StoreEngine(
            try await StoreOpening.open(medium, provision: provision, keepsCopiesTogether: keepsCopiesTogether))
    }

    // MARK: - Reading

    /// The newest revision of the collection `name`; nil when nothing was ever committed to it.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` and ``StoreFailure/medium``, as all that read do.
    public func head(of name: StoreName) async throws(StoreFailure) -> CollectionRow? {
        try await head(of: name, in: current.state)
    }

    /// The collection `name` as `state` has it; nil when nothing was ever committed to it by then.
    func head(of name: StoreName, in state: UserState) async throws(StoreFailure) -> CollectionRow? {
        try await space.headsRoot(state.heads).collections.row(name, in: space)
    }

    /// Revision `revision` of the collection `name`; nil for revision 0, the empty one before its first
    /// commit.
    ///
    /// - Throws: ``StoreFailure/noSuchRevision`` when the collection did not come to it, or does not keep
    ///   it any more.
    public func revision(_ revision: UInt64, of name: StoreName) async throws(StoreFailure) -> HistoryRow? {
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
    public func revision(before revision: UInt64, of name: StoreName) async throws(StoreFailure) -> UInt64? {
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

    /// The value the entry `name` stands for in `entries`, a revision's; nil when there is no such entry.
    public func value(of name: StoreName, in entries: StoredLink?) async throws(StoreFailure) -> StoredLink? {
        try await StoredTree<EntryRow>(root: entries).row(name, in: space)?.value
    }

    /// Reads the value that `link` names into `buffer`, checks it, and gives the buffer back, with nothing
    /// in it after the value's object, and the object's links.
    ///
    /// - Precondition: `buffer` holds as many blocks as `link` says.
    public func read(
        _ link: StoredLink,
        into buffer: consuming Medium.Buffer
    ) async throws(StoreFailure) -> ReadObject<Medium.Buffer> {
        try await space.read(link, into: buffer)
    }

    // MARK: - Writing

    /// Writes `object`, unless it is among `known`, and gives its link and its buffer back.
    ///
    /// `known` is what its writer was shown: a link to anything else is refused, and an equal object
    /// elsewhere in the store is not looked for. The bytes after the object are cleared, so that none of
    /// the writer's memory reaches the medium, and no address reaches the writer.
    ///
    /// - Throws: ``StoreFailure/absent`` when the object links to one that is not known;
    ///   ``StoreFailure/full(needing:)``, ``StoreFailure/medium`` and ``StoreFailure/ended``.
    public mutating func put(
        _ object: consuming ClientObject<Medium.Buffer>,
        knowing known: KnownObjects
    ) async throws(StoreFailure) -> StoredObject<Medium.Buffer> {
        guard !hasEnded else {
            throw .ended
        }

        let header = object.header

        if let link = known[object.digest] {
            var buffer = object.takeBuffer()
            buffer.withMutableBytes { $0.clear(header.objectByteCount..<$0.count) }
            return StoredObject(link: link, buffer: buffer)
        }

        var links: [LocationPair] = []

        for digest in object.links {
            guard let link = known[digest] else {
                throw .absent
            }

            links.append(link.places)
        }

        let reserve = space.layout.workingReserve + StoreLayout.emergencyReserve

        guard header.blockCount + reserve <= freeBlockCount else {
            throw .full(needing: header.blockCount + reserve)
        }

        if space.blocks.changedZoneCount >= Self.maximumChangedZoneCount {
            try await checkpoint()
        }

        let digest = object.digest
        return try await space.write(
            object.takeBuffer(), header: header, digest: digest, links: links, leaving: reserve)
    }

    /// Makes `entries` with `edits` the next revision of the collection `name`, durably, and returns it.
    ///
    /// `entries` are the newest revision's, or an older one's to go back to. The revision that was the newest
    /// goes into the history, when the collection keeps one: `keepsHistory` says so at its first commit, and
    /// must say the same ever after. Only a commit that just removes may leave that revision out, in a store
    /// too full to keep it.
    ///
    /// - Throws: ``StoreFailure/full(needing:)``, ``StoreFailure/otherPolicy`` and ``StoreFailure/ended``, and what
    ///   reading throws, all of which leave the collection as it was. When ``hasEnded`` is true after a
    ///   failure, the commit may have been done or not.
    public mutating func commit(
        _ edits: EntryEdits,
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

        let edits = edits.rows
        let tree = StoredTree<EntryRow>(root: entries)
        let older = keepsHistory ? try await history(of: name) : StoredTree(root: nil)
        let aging: [TreeEdit<HistoryRow>] = keepsHistory ? before.map { [.put($0.asHistory)] } ?? [] : []

        // The rows' keys alone decide how many nodes change, so they need no links yet.
        let nodeCount =
            try await tree.nodeCount(toApply: edits, in: space)
            + root.collections.nodeCount(toApply: [.put(row(name, after: before, keepsHistory, nil))], in: space) + 1
        let historyNodeCount =
            try await older.nodeCount(toApply: aging, in: space)
            + histories.nodeCount(toApply: historyEdits(name, keepsHistory, older), in: space)
        let room = CommitRoom(
            kind: try await kind(of: edits, in: tree, after: before), blockCount: nodeCount * StoreEngine.copyCount,
            historyBlockCount: historyNodeCount * StoreEngine.copyCount)
        let keepsBefore = try room.keepsRevisionBefore(with: freeBlockCount, in: space.layout)

        let committed = row(name, after: before, keepsHistory, try await tree.applying(edits, in: &space).root)
        let collections = try await root.collections.applying([.put(committed)], in: &space)
        var histories = histories

        if keepsBefore {
            let aged = try await older.applying(aging, in: &space)
            histories = try await histories.applying(historyEdits(name, keepsHistory, aged), in: &space)
        }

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
        let neededBlockCount = nodeCount * StoreEngine.copyCount + StoreLayout.emergencyReserve

        guard neededBlockCount <= freeBlockCount else {
            throw .full(needing: neededBlockCount)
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
    /// durably, with every object written so far. `sweptFreeBlockCount` are free after a cycle that just
    /// made room; nil otherwise.
    ///
    /// - Throws: ``StoreFailure/medium``, after which the medium may hold the new publication or the old
    ///   one.
    mutating func publish(
        heads: StoredLink?,
        histories: StoredLink?,
        sweptFreeBlockCount: Int? = nil
    ) async throws(StoreFailure) {
        // Until the last flush is answered nobody knows which publication the medium holds: an error on
        // the way, or a cancelled task, leaves the engine ended.
        hasEnded = true
        let generation = current.generation + 1
        let map = try await space.blocks.write(to: space.medium)

        let next = Publication(
            generation: generation, blockCount: current.blockCount, freeBlockCount: space.blocks.freeBlockCount,
            sweptFreeBlockCount: sweptFreeBlockCount ?? current.sweptFreeBlockCount, map: map,
            predecessor: current.checksum,
            state: heads.map { UserState(generation: generation, heads: $0) } ?? current.state,
            previousState: heads == nil ? current.previousState : current.state, histories: histories)

        // Everything the new publication reaches is durable before anything says that it is current.
        try await space.medium.flush()
        try await space.write(next)
        try await space.medium.flush()

        space.blocks.settle(map)
        previous = current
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

    /// What a commit of `edits` to the entries `tree` does, when the collection's newest revision is `before`.
    private func kind(
        of edits: [TreeEdit<EntryRow>],
        in tree: StoredTree<EntryRow>,
        after before: CollectionRow?
    ) async throws(StoreFailure) -> CommitRoom.Kind {
        guard let before, let first = edits.first, tree.root == before.entries, !edits.contains(where: { $0.isPut })
        else {
            return .ordinary
        }

        guard edits.count == 1, try await tree.row(first.key, in: space) != nil else {
            return .removal
        }

        return .lastRemoval
    }

    /// What makes `older` the history of the collection `name`; nothing when it keeps none.
    private func historyEdits(
        _ name: StoreName,
        _ keepsHistory: Bool,
        _ older: StoredTree<HistoryRow>
    ) -> [TreeEdit<CollectionHistoryRow>] {
        keepsHistory ? [.put(CollectionHistoryRow(name: name, revisions: older.root))] : []
    }
}
