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
        try await restoreCopies(of: pair, in: slots, on: medium)

        if pair.current.generation == Publication.firstGeneration && !slots.isFirstBlockBlank {
            try await clearFreshMark(on: medium)
        }

        let blocks = BlockMap(
            layout: layout, current: pair.current.map, previous: pair.predecessor?.map ?? .initial,
            keepsCopiesTogether: keepsCopiesTogether)
        let space = ObjectSpace(medium: medium, layout: layout, blocks: blocks)
        try await checkRoots(of: pair, in: space)
        return Opened(space: space, current: pair.current, previous: pair.predecessor)
    }

    // MARK: - Opening a store that is there

    /// Writes again the copies of both publications that are not whole, which the last loss of power cut
    /// short: the next publication leaves these two alone to fall back on.
    private static func restoreCopies(
        of pair: PublicationSlots.Pair,
        in slots: PublicationSlots,
        on medium: borrowing Medium
    ) async throws(StoreFailure) {
        var isRestored = false

        for publication in pair.all {
            for block in slots.blocksWithout(publication) {
                var buffer = try medium.makeBuffer(blockCount: 1)
                buffer.withMutableBytes { publication.store(into: &$0) }
                _ = try await medium.write(buffer, at: block)
                isRestored = true
            }
        }

        guard isRestored else {
            return
        }

        try await medium.flush()
        let layout = StoreLayout(blockCount: pair.current.blockCount)

        guard let layout, try await PublicationSlots(on: medium, layout).pair() == pair else {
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

        try await check(publication, at: copies, in: space)
        try await clearFreshMark(on: space.medium)
        return Opened(space: space, current: publication, previous: nil)
    }

    /// Reads back what a format wrote, its root in `copies`: a medium that forgets what it is given
    /// answers as one that does not.
    private static func check(
        _ publication: Publication,
        at copies: BlockPair,
        in space: borrowing ObjectSpace<Medium>
    ) async throws(StoreFailure) {
        let slots = try await PublicationSlots(on: space.medium, space.layout)

        guard slots.blocksWithout(publication).isEmpty else {
            throw .notKept
        }

        do throws(StoreFailure) {
            var blocks = BlockMap(layout: space.layout, current: publication.map, previous: .initial)
            _ = try await space.headsRoot(publication.state.heads)

            for block in [copies.primary, copies.mirror] {
                guard try await blocks.isTaken(block, on: space.medium) else {
                    throw .notKept
                }
            }
        } catch .damaged {
            throw .notKept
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
