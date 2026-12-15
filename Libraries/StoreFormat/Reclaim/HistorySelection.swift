import _Concurrency

/// Choosing which older revisions stay: of those young enough for the ``AgeRule``, as many as there is room
/// for, the newest of all collections first.
///
/// What a revision costs are the blocks nothing else that stays needs. So everything that stays anyway is
/// marked first. Then each revision is followed from its entries, and its blocks are marked for the time
/// being: they stay marked when there is room for all of them, and are unmarked again when there is not,
/// and the next older one is tried.
///
/// The marks say what revisions cost, and free nothing: what was stored meanwhile, or opened, is not
/// in them.
struct HistorySelection: Sendable {
    /// A revision that is being tried.
    private struct Trial {
        /// Whose it is, of ``cursors``.
        let index: Int

        /// The walk from its entries.
        var walk: StoreWalk

        /// Where its marks are being settled; nil while the walk goes on.
        var settledZone: Int?
    }

    /// Older revisions may take one block of this many of the pool.
    private static let poolShare = 5

    /// And no more than one of this many that would be free without them.
    private static let freeShare = 2

    /// The state whose collections are gone through.
    private let state: UserState

    /// How much memory a walk may take.
    private let limits: StoreWalk.Limits

    /// The walk over what stays anyway.
    private var mandatory: RootWalk

    /// The collections, once they were read.
    private var collections: StoredTree<CollectionRow>?

    /// The histories of those collections.
    private let histories: StoredTree<CollectionHistoryRow>

    /// The rows of ``histories`` read last that were not looked at yet, the next one last.
    private var foundRows: [CollectionHistoryRow] = []

    /// The last name read of ``histories``.
    private var lastName: StoreName?

    /// Whether every collection has its cursor.
    private var hasFoundAll = false

    /// Where it is in each collection that has older revisions.
    private var cursors: [RevisionCursor] = []

    /// How many more blocks older revisions may take; nil until what stays anyway was marked.
    private var blocksLeft: Int?

    /// How many blocks were gone through for revisions that were turned down.
    private var rejectedBlockCount = 0

    /// The revision being tried.
    private var trial: Trial?

    /// What was chosen: every collection that has older revisions.
    var choices: [RevisionChoice] { cursors.map { $0.choice } }

    /// The choice among the older revisions that `publication` leads to.
    init(of publication: Publication, limits: StoreWalk.Limits) {
        state = publication.state
        self.limits = limits
        histories = StoredTree(root: publication.histories)
        mandatory = RootWalk(
            StoreWalk(marking: .protected, skippingOlderRevisions: true, limits: limits),
            from: RootWalk.roots(of: publication))
    }

    /// Goes on with the choice, and returns whether there is more to do.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` and ``StoreFailure/medium``. Nothing was chosen then.
    mutating func step<Medium: StoreMedium & ~Copyable>(
        pins: Pins,
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) -> Bool {
        guard hasFoundAll else {
            try await findCollections(in: space)
            return true
        }

        guard !cursors.isEmpty else {
            return false
        }

        guard let blocksLeft else {
            if try await !mandatory.step(pins: pins, in: &space) {
                blocksLeft = Self.allowance(in: space.layout, besides: mandatory.walk.foundBlockCount)
            }

            return true
        }

        if trial != nil {
            try await goOnTrying(blocksLeft, in: &space)
            return true
        }

        if let index = cursors.firstIndex(where: { $0.isSearching }) {
            try await cursors[index].search(in: space)
            return true
        }

        return try await tryNext(in: &space)
    }

    /// How many blocks older revisions may take in a store of `layout` where `mandatoryBlockCount` are
    /// taken by what stays anyway.
    static func allowance(in layout: StoreLayout, besides mandatoryBlockCount: Int) -> Int {
        let reserve = layout.workingReserve + StoreLayout.emergencyReserve
        let free = max(0, layout.pool.count - mandatoryBlockCount - reserve)
        return min(layout.pool.count / poolShare, free / freeShare)
    }

    // MARK: - Collections

    /// Reads the next collections that have a history, or makes the cursor of one that was read.
    private mutating func findCollections<Medium: StoreMedium & ~Copyable>(
        in space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) {
        guard let collections else {
            self.collections = try await space.headsRoot(state.heads).collections
            return
        }

        guard let row = foundRows.popLast() else {
            foundRows = try await histories.rows(after: lastName, in: space).reversed()
            hasFoundAll = foundRows.isEmpty
            lastName = foundRows.first?.key
            return
        }

        guard let revisions = row.revisions else {
            return
        }

        guard let head = try await collections.row(row.key, in: space) else {
            throw .damaged(block: revisions.places.primary.block)
        }

        cursors.append(RevisionCursor(name: row.key, head: head.revision, revisions: StoredTree(root: revisions)))
    }

    // MARK: - Trying revisions

    /// Starts to try the newest revision that was not tried, and returns whether there was one.
    private mutating func tryNext<Medium: StoreMedium & ~Copyable>(
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) -> Bool {
        var newest: (index: Int, row: HistoryRow)?

        for index in cursors.indices {
            if let row = cursors[index].upcoming, newest.map({ $0.row.generation < row.generation }) ?? true {
                newest = (index, row)
            }
        }

        guard let newest else {
            return false
        }

        guard let entries = newest.row.entries else {
            cursors[newest.index].accept()
            return true
        }

        var walk = StoreWalk(marking: .tentative, limits: limits)
        space.marks?.forgetTouched()
        try await walk.begin(at: entries, as: .entries, in: &space)
        trial = Trial(index: newest.index, walk: walk)
        return true
    }

    /// Goes on with the revision being tried, which may take `blocksLeft` blocks.
    private mutating func goOnTrying<Medium: StoreMedium & ~Copyable>(
        _ blocksLeft: Int,
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) {
        // Never the trial itself: its queue would be copied at each step.
        guard let index = trial?.index, let cost = trial?.walk.foundBlockCount else {
            return
        }

        let isAccepted = cost <= blocksLeft

        guard let zone = trial?.settledZone else {
            if isAccepted && trial?.walk.isDone == false {
                try await trial?.walk.step(in: &space)
            } else {
                trial?.walk.abandon()
                trial?.settledZone = 0
            }

            return
        }

        guard space.marks != nil else {
            throw .medium
        }

        if let next = space.marks?.touched.first(from: zone) {
            try await space.marks?.settleTentative(inZone: next, isAccepted: isAccepted, on: space.medium)
            trial?.settledZone = next + 1
            return
        }

        trial = nil

        if isAccepted {
            self.blocksLeft = blocksLeft - cost
            cursors[index].accept()
        } else {
            reject(index, cost: cost, in: space.layout)
        }
    }

    /// Drops the revision that was tried of the collection at `index`, for which `cost` blocks were gone
    /// through, and all others once as many were as the pool has: a cycle is to take no longer than about
    /// two walks over everything.
    private mutating func reject(_ index: Int, cost: Int, in layout: StoreLayout) {
        cursors[index].reject()
        rejectedBlockCount += cost

        if rejectedBlockCount >= layout.pool.count {
            for index in cursors.indices {
                cursors[index].rejectRest()
            }
        }
    }
}
