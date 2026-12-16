import _Concurrency

/// Opening a store: finding its current publication, or making the first one in an extent marked new.
enum StoreOpening<Medium: StoreMedium & ~Copyable> {
    /// A store that was found or made.
    struct Opened: ~Copyable {
        /// Its objects and free blocks.
        var space: ObjectSpace<Medium>

        /// Its current publication.
        let current: Publication

        /// The one before it; nil when the store was just made.
        let previous: Publication?
    }

    /// Opens the store on `medium`, or makes one when `provision` allows it and the extent bears its
    /// mark.
    ///
    /// - Throws: What ``StoreEngine/open(_:provision:keepsCopiesTogether:)`` does.
    static func open(
        _ medium: consuming Medium,
        provision: StoreProvision,
        keepsCopiesTogether: Bool
    ) async throws(StoreFailure) -> Opened {
        guard let layout = StoreLayout(blockCount: medium.blockCount) else {
            throw .tooSmall
        }

        let slots = try await PublicationSlots(on: medium, layout)

        guard let pair = try slots.pair() else {
            return try await format(
                medium, layout, provision: provision, keepsCopiesTogether: keepsCopiesTogether)
        }

        // What the last life wrote may still be in the medium's cache alone. Nothing may be shown of it
        // that a loss of power could still take back.
        try await medium.flush()
        let blocks = BlockMap(
            layout: layout, current: pair.current.map, previous: pair.predecessor?.map ?? .initial,
            keepsCopiesTogether: keepsCopiesTogether)
        let space = ObjectSpace(medium: medium, layout: layout, blocks: blocks)
        try await checkRoots(of: pair, in: space)

        // A cut after the first publication can leave its verification unfinished. Check the same
        // paths as a fresh format before changing anything on the disk.
        let isFinishingFormat = pair.current.generation == Publication.firstGeneration && !slots.isFirstBlockBlank

        if isFinishingFormat {
            try await checkAllocation(of: pair.current, in: space)
        }

        try await restoreCopies(of: pair, in: slots, using: space)

        if isFinishingFormat {
            try await completeCopies(of: pair.current, in: space)
            try await clearFreshMark(on: space.medium)
        }

        return Opened(space: space, current: pair.current, previous: pair.predecessor)
    }

    // MARK: - Opening a store that is there

    /// Writes again the copies of both publications that are not whole, which the last loss of power cut
    /// short: the next publication leaves these two alone to fall back on.
    private static func restoreCopies(
        of pair: PublicationSlots.Pair,
        in slots: PublicationSlots,
        using space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) {
        var isRestored = false

        for publication in pair.all {
            for block in slots.blocksWithout(publication) {
                var buffer = try space.medium.makeBuffer(blockCount: 1)
                buffer.withMutableBytes { publication.store(into: &$0) }
                _ = try await space.medium.write(buffer, at: block)
                isRestored = true
            }
        }

        guard isRestored else {
            return
        }

        try await space.medium.flush()

        // Selecting the same pair only proves that one copy of each survived.
        let restored = try await PublicationSlots(on: space.medium, space.layout)

        guard try restored.pair() == pair, pair.all.allSatisfy({ restored.blocksWithout($0).isEmpty }) else {
            throw .notKept
        }
    }

    /// Checks that each root either publication names has a whole copy.
    private static func checkRoots(
        of pair: PublicationSlots.Pair,
        in space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) {
        var heads: [StoredLink] = []
        var histories: [StoredLink] = []

        for publication in pair.all {
            for state in [publication.state, publication.previousState] {
                if let state, !heads.contains(state.heads) {
                    heads.append(state.heads)
                }
            }

            if let root = publication.histories, !histories.contains(root) {
                histories.append(root)
            }
        }

        for root in heads {
            _ = try await space.headsRoot(root)
        }

        for root in histories {
            _ = try await StoredTree<CollectionHistoryRow>.node(root, at: .root, in: space)
        }
    }

    // MARK: - Making a store

    /// Makes an empty store on `medium`, which holds none.
    ///
    /// - Throws: ``StoreFailure/notProvisioned`` when the extent does not bear the mark that `provision`
    ///   says, ``StoreFailure/notKept`` and ``StoreFailure/medium``.
    private static func format(
        _ medium: consuming Medium,
        _ layout: StoreLayout,
        provision: StoreProvision,
        keepsCopiesTogether: Bool
    ) async throws(StoreFailure) -> Opened {
        guard case .fresh(let firstBlock) = provision else {
            throw .notProvisioned
        }

        let mark = FreshMark(firstBlock: firstBlock, blockCount: layout.blockCount)
        let first = try await medium.read(FreshMark.block, into: try medium.makeBuffer(blockCount: 1))

        guard first.withBytes({ mark.isIn($0) }) else {
            throw .notProvisioned
        }

        let blocks = BlockMap(
            layout: layout, current: .initial, previous: .initial, keepsCopiesTogether: keepsCopiesTogether)
        var space = ObjectSpace(medium: medium, layout: layout, blocks: blocks)

        // The same blocks each time, so that a format cut short is done over in its own place.
        let copies = BlockPair(primary: layout.pool.lowerBound, mirror: layout.pool.upperBound - 1)
        try await space.blocks.take(copies.primary..<copies.primary + 1, on: space.medium)
        try await space.blocks.take(copies.mirror..<copies.mirror + 1, on: space.medium)
        let heads = try await space.write(HeadsRoot().encoded(), at: copies)
        let map = try await space.blocks.write(to: space.medium)
        try await space.medium.flush()

        let publication = Publication(
            generation: Publication.firstGeneration, blockCount: layout.blockCount,
            freeBlockCount: space.blocks.freeBlockCount, sweptFreeBlockCount: space.blocks.freeBlockCount, map: map,
            predecessor: nil, state: UserState(generation: Publication.firstGeneration, heads: heads),
            previousState: nil, histories: nil)
        try await space.write(publication)
        try await space.medium.flush()
        space.blocks.settle(map)

        try await check(publication, in: space)
        try await clearFreshMark(on: space.medium)
        return Opened(space: space, current: publication, previous: nil)
    }

    /// Reads back what a format wrote: a medium that forgets what it is given
    /// answers as one that does not.
    private static func check(
        _ publication: Publication,
        in space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) {
        let slots = try await PublicationSlots(on: space.medium, space.layout)

        guard slots.blocksWithout(publication).isEmpty else {
            throw .notKept
        }

        do throws(StoreFailure) {
            _ = try await space.headsRoot(publication.state.heads)
            try await checkAllocation(of: publication, in: space)
        } catch .damaged {
            throw .notKept
        }

        try await completeCopies(of: publication, in: space)
    }

    /// Reads both copies of the root that the first publication names, and of the maps on the way to that, which are
    /// all it has. A bad copy is written again: any other read is content with one.
    ///
    /// - Throws: ``StoreFailure/notKept`` when a copy is not there even then, and ``StoreFailure/medium``.
    private static func completeCopies(
        of publication: Publication,
        in space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) {
        var report = ScrubReport()
        let heads = publication.state.heads
        _ = try await space.examine(heads, repairing: true, &report)

        for copy in heads.places.copies {
            try await MapScrub.examinePath(to: copy.block, under: publication.map, in: space, &report)
        }

        guard report.lostCount == 0, report.repairedCopyCount == report.badCopyCount else {
            throw .notKept
        }
    }

    /// Reads the maps from disk, without the formatting engine's cached paths, down to both root copies.
    private static func checkAllocation(
        of publication: Publication,
        in space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) {
        var blocks = BlockMap(layout: space.layout, current: publication.map, previous: .initial)

        for copy in publication.state.heads.places.copies {
            guard try await blocks.isTaken(copy.block, on: space.medium) else {
                throw .damaged(block: copy.block)
            }
        }
    }

    /// Clears the mark of a new extent, now that a store is durable there.
    private static func clearFreshMark(on medium: borrowing Medium) async throws(StoreFailure) {
        _ = try await medium.write(try medium.makeBuffer(blockCount: 1), at: FreshMark.block)
        try await medium.flush()
        let cleared = try await medium.read(FreshMark.block, into: try medium.makeBuffer(blockCount: 1))

        guard cleared.withBytes({ $0.isZero }) else {
            throw .notKept
        }
    }
}

extension ObjectSpace where Medium: ~Copyable {
    /// The root of a state of the store that `link` names.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` and ``StoreFailure/medium``.
    func headsRoot(_ link: StoredLink) async throws(StoreFailure) -> HeadsRoot {
        let object = try await object(of: link)

        do {
            return try HeadsRoot(object)
        } catch {
            throw .damaged(block: link.places.primary.block)
        }
    }

    /// Writes `publication` to both blocks of its slot.
    ///
    /// - Throws: ``StoreFailure/medium``; the medium may hold it or not.
    func write(_ publication: Publication) async throws(StoreFailure) {
        var buffer = try medium.makeBuffer(blockCount: 1)
        buffer.withMutableBytes { publication.store(into: &$0) }
        try await medium.writeCopies(buffer, at: layout.publicationBlocks(slot: publication.slot))
    }
}
