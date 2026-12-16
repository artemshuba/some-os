import _Concurrency

/// Following links from a root through everything under it, in memory of a fixed size however deep the
/// links go and however much there is.
///
/// The objects on the way down wait in a queue. When it is full, the oldest one leaves it, and its
/// ``BlockMark/pending`` mark alone says that its links are still to be followed. Once the queue is
/// empty, the marks are searched for such objects, and each is read again and its links gone through
/// from the first. Only an object just found makes another leave, so no object is read more often than
/// a few times, and a chain of a million objects takes a few million reads.
///
/// Each step reads one object at most and the list of the pieces of another, or searches one zone's marks,
/// so that clients get their turn between two.
///
/// A scrub's walk also reads what has no links, and both copies of what has two. It notes what it finds damaged,
/// and goes on past it.
struct StoreWalk: Sendable {
    /// How much memory a walk may take.
    struct Limits: Sendable {
        /// The most objects in the queue.
        var objectCount = 64

        /// The most links kept in memory of the objects in it, which hold more on the disk. At least one
        /// object's are, however many it has.
        var linkCount = 768
    }

    /// An object whose links are being followed.
    private struct Waiting {
        /// The object.
        let link: StoredLink

        /// What it is, as its parent says, or the object itself once it is read; nil when nothing says it.
        var kind: ObjectKind?

        /// Whether it is a node of a tree with nothing under it but rows, once it is read.
        var isLeaf = false

        /// Its links; nil until it is read, and again when there is no memory for them.
        var links: [StoredLink]?

        /// Which of them is next.
        var next = 0

        /// Whether a scrub may write a copy of it again.
        var mayRepair = false

        /// Whether it was read before.
        var wasRead = false
    }

    /// The most links one step looks at.
    private static let stepLinkCount = 64

    /// How many objects were read, each time they were.
    private(set) var readCount = 0

    /// How many blocks the objects take that were found.
    private(set) var foundBlockCount = 0

    /// What a scrub found so far; nil for a walk that only looks for what is reached, and ends at damage.
    private(set) var report: ScrubReport?

    /// What an object's blocks are marked once it needs nothing more.
    private let mark: BlockMark

    /// Whether the entries of older revisions are left out.
    private let skipsOlderRevisions: Bool

    /// How much memory it may take.
    private let limits: Limits

    /// The objects on the way down, the last found the last.
    private var queue: [Waiting] = []

    /// How many objects are marked pending, those in the queue among them.
    private var pendingCount = 0

    /// Where the search for pending objects goes on once the queue is empty.
    private var searchBlock = 0

    /// Whether the search came to the store's end since it last found something.
    private var hasSearchedToTheEnd = false

    /// Whether nothing is left to follow.
    var isDone: Bool { queue.isEmpty && pendingCount == 0 }

    /// A walk that marks what it finds `mark`, and leaves the entries of older revisions out when
    /// `skippingOlderRevisions` is true.
    init(marking mark: BlockMark, skippingOlderRevisions: Bool = false, limits: Limits) {
        self.mark = mark
        self.limits = limits
        skipsOlderRevisions = skippingOlderRevisions
    }

    /// A scrub's walk, which adds what it finds to `report`.
    init(adding report: ScrubReport, limits: Limits) {
        self.init(marking: .protected, limits: limits)
        self.report = report
    }

    /// Has the walk follow `root` next, which is of `kind`, or of any when that is nil.
    ///
    /// - Precondition: ``isDone``.
    /// - Throws: ``StoreFailure/damaged(block:)`` and ``StoreFailure/medium``, as ``step(in:)`` does. The
    ///   marks are then of no use. A scrub's walk throws the first only for the marks themselves.
    mutating func begin<Medium: StoreMedium & ~Copyable>(
        at root: StoredLink,
        as kind: ObjectKind?,
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) {
        precondition(isDone, "a walk starts at a root before it is done with another")
        _ = try await find(root, as: kind, in: &space)
    }

    /// Goes on with what is left.
    mutating func step<Medium: StoreMedium & ~Copyable>(
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) {
        guard let last = queue.indices.last else {
            return try await search(in: &space)
        }

        if queue[last].links == nil {
            let waiting = queue[last]
            queue[last].wasRead = true

            guard let object = try await read(waiting, in: &space) else {
                return try await finishLast(in: &space)
            }

            keepLinks(of: object, at: last)
        }

        let links = queue[last].links ?? []
        let end = min(links.count, queue[last].next + Self.stepLinkCount)

        while queue[last].next < end {
            let link = links[queue[last].next]
            queue[last].next += 1

            // An object just found to have links goes first: the others wait until it is done.
            if try await find(link, as: queue[last].kind?.linked(by: link, isLeaf: queue[last].isLeaf), in: &space) {
                return
            }
        }

        if end == links.count {
            try await finishLast(in: &space)
        }
    }

    /// Leaves what is left, whose marks the caller takes back.
    mutating func abandon() {
        queue = []
        pendingCount = 0
    }

    // MARK: - Objects found

    /// Marks the object that `link` names, unless it was found before, and returns whether that is enough for
    /// one step: the object was put in the queue for the sake of its links, or the list of its pieces was read.
    private mutating func find<Medium: StoreMedium & ~Copyable>(
        _ link: StoredLink,
        as kind: ObjectKind?,
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) -> Bool {
        let primary = link.places.primary

        guard space.layout.holds(link.places) else {
            try await noteLoss(at: primary.block, after: .damaged(block: primary.block), in: space)
            return false
        }

        guard let known = try await space.marks?.mark(of: primary.block, on: space.medium) else {
            throw .medium
        }

        guard known == .unseen else {
            return false
        }

        let mayRepair = try await mayRepair(link, in: &space)
        let pieces = try await pieces(of: link, repairing: mayRepair, in: &space)

        for blocks in link.places.copies.map({ $0.blocks }) + (pieces ?? []) {
            foundBlockCount += blocks.count
            try await Self.set(mark, for: blocks, in: &space)
        }

        // Where the pieces of a scrub's object lie is lost, and the object with it.
        guard pieces != nil else {
            return true
        }

        let waiting = Waiting(link: link, kind: kind, mayRepair: mayRepair)

        // What says where it lies says that it leads nowhere, too, so only a scrub reads it.
        guard primary.hasLinks else {
            if report != nil {
                _ = try await read(waiting, in: &space)
            }

            return report != nil || primary.isFragmented
        }

        try await Self.set(.pending, for: primary.block..<primary.block + 1, in: &space)
        pendingCount += 1

        if queue.count >= limits.objectCount {
            // One that lies there twice stays if it can: it is found again by its first copy alone.
            queue.remove(at: queue.firstIndex { $0.link.places.mirror == nil } ?? 0)
        }

        queue.append(waiting)
        return true
    }

    /// Takes the last object out of the queue, which needs nothing more.
    private mutating func finishLast<Medium: StoreMedium & ~Copyable>(
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) {
        let primary = queue.removeLast().link.places.primary.block
        pendingCount -= 1
        try await Self.set(mark, for: primary..<primary + 1, in: &space)
    }

    /// Whether a scrub may write a copy of the object of `link` again, which is about to be marked: not when
    /// something else that was found, or stored since, lies where its second copy should.
    private func mayRepair<Medium: StoreMedium & ~Copyable>(
        _ link: StoredLink,
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) -> Bool {
        guard report != nil, let mirror = link.places.mirror else {
            return false
        }

        return try await space.marks?.mark(of: mirror.block, on: space.medium) == .unseen
    }

    /// The pieces of the object of `link`, none when it lies in one; nil when a scrub found no whole list of them.
    private mutating func pieces<Medium: StoreMedium & ~Copyable>(
        of link: StoredLink,
        repairing mayRepair: Bool,
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) -> [Range<Int>]? {
        guard link.places.primary.isFragmented else {
            return []
        }

        guard var found = report else {
            return try await space.runs(of: link)
        }

        let pieces = try await space.examinePieces(of: link, repairing: mayRepair, &found)
        report = found
        return pieces
    }

    /// Reads the object of `waiting`, all its copies when it is a scrub's and was not read before; nil when it is
    /// lost to a scrub.
    private mutating func read<Medium: StoreMedium & ~Copyable>(
        _ waiting: Waiting,
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) -> WalkedObject? {
        let primary = waiting.link.places.primary.block
        let object: WalkedObject?
        readCount += 1

        if var found = report, !waiting.wasRead {
            object = try await space.examine(waiting.link, repairing: waiting.mayRepair, &found)
            report = found
        } else {
            do throws(StoreFailure) {
                object = try await space.walkedObject(of: waiting.link)
            } catch {
                try await noteLoss(at: primary, after: error, in: space)
                return nil
            }
        }

        guard let object, let kind = waiting.kind, kind != object.kind else {
            return object
        }

        try await noteLoss(at: primary, after: .damaged(block: primary), in: space)
        return nil
    }

    /// Notes for a scrub that what lies from `block` on is lost, after `failure`.
    ///
    /// - Throws: `failure` when the walk is no scrub's, or the medium does nothing any more.
    private mutating func noteLoss<Medium: StoreMedium & ~Copyable>(
        at block: Int,
        after failure: StoreFailure,
        in space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) {
        guard report != nil else {
            throw failure
        }

        try await space.checkMedium(after: failure)
        report?.noteLoss(at: block)
    }

    /// Keeps the links of `object`, which is the one at `index` in the queue, and lets those of the oldest
    /// others go that there is no memory for.
    private mutating func keepLinks(of object: WalkedObject, at index: Int) {
        let leadsToOlderRevisions = object.kind == .revisions && object.isLeaf
        queue[index].kind = object.kind
        queue[index].isLeaf = object.isLeaf
        queue[index].links = skipsOlderRevisions && leadsToOlderRevisions ? [] : object.links
        var keptCount = queue.reduce(0) { $0 + ($1.links?.count ?? 0) }

        for older in queue.indices where older != index && keptCount > limits.linkCount {
            keptCount -= queue[older].links?.count ?? 0
            queue[older].links = nil
        }
    }

    /// Looks for a pending object in one zone, and takes it into the queue, which is empty.
    private mutating func search<Medium: StoreMedium & ~Copyable>(
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) {
        guard pendingCount > 0 else {
            return
        }

        guard space.marks != nil else {
            throw .medium
        }

        guard let zone = space.marks?.touched.first(from: searchBlock / StoreLayout.zoneBlockCount) else {
            // Nothing pending anywhere, and yet something is owed: the marks are not what was set.
            guard !hasSearchedToTheEnd else {
                throw .damaged(block: space.layout.scratch.lowerBound)
            }

            hasSearchedToTheEnd = true
            searchBlock = 0
            return
        }

        searchBlock = max(searchBlock, zone * StoreLayout.zoneBlockCount)

        guard let block = try await space.marks?.firstPending(from: searchBlock, on: space.medium) else {
            searchBlock = (zone + 1) * StoreLayout.zoneBlockCount
            return
        }

        searchBlock = block + 1
        hasSearchedToTheEnd = false
        readCount += 1

        do throws(StoreFailure) {
            let object = try await space.walkedObject(at: block)
            queue.append(Waiting(link: object.link, kind: object.kind, wasRead: true))
            keepLinks(of: object, at: 0)
        } catch {
            // It was whole when the scrub came to it first.
            try await noteLoss(at: block, after: error, in: space)
            pendingCount -= 1
            try await Self.set(mark, for: block..<block + 1, in: &space)
        }
    }

    /// Marks `blocks` `mark`.
    private static func set<Medium: StoreMedium & ~Copyable>(
        _ mark: BlockMark,
        for blocks: Range<Int>,
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) {
        guard try await space.marks?.set(mark, for: blocks, on: space.medium) != nil else {
            throw .medium
        }
    }
}
