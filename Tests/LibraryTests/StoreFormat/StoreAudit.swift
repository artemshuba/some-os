import Testing

@testable import StoreFormat

/// Everything one publication of a store reaches, followed link by link: what no write may touch while
/// the publication is the current one or the one before it.
struct StoreAudit {
    /// The blocks reached, the publication's own two and its maps' included.
    private(set) var blocks: Set<Int> = []

    /// The blocks of the pool among them.
    private(set) var poolBlocks: Set<Int> = []

    /// Where everything lies that is stored twice: the publication, its maps, the store's own objects, and the
    /// lists of the pieces of others.
    private(set) var copies: [BlockPair] = []

    /// Where the store's own objects among what it reaches lie, which have two copies.
    private(set) var mirroredLinks: [LocationPair] = []

    /// Where everything lies.
    private let layout: StoreLayout

    /// Follows all links of `publication` on `disk`.
    init(of publication: Publication, on disk: SimulatedDisk) async throws {
        layout = try #require(StoreLayout(blockCount: publication.blockCount))
        let medium = SimulatedMedium(disk: disk)
        let space = ObjectSpace(
            medium: medium, layout: layout,
            blocks: BlockMap(layout: layout, current: publication.map, previous: .initial))
        add(layout.publicationBlocks(slot: publication.slot))
        try await followMap(publication.map, at: layout.topMap, on: medium)

        for state in [publication.state, publication.previousState] {
            if let state {
                let heads = try await space.headsRoot(state.heads)
                try await add(state.heads, in: space)

                for row in try await follow(heads.collections, in: space) {
                    try await followEntries(row.entries, in: space)
                }
            }
        }

        for row in try await follow(StoredTree<CollectionHistoryRow>(root: publication.histories), in: space) {
            for revision in try await follow(StoredTree<HistoryRow>(root: row.revisions), in: space) {
                try await followEntries(revision.entries, in: space)
            }
        }
    }

    /// The current publication on `disk`, and the one before it.
    static func pair(on disk: SimulatedDisk) async throws -> [Publication] {
        let layout = try #require(StoreLayout(blockCount: disk.blockCount))
        return try await PublicationSlots(on: SimulatedMedium(disk: disk), layout).pair()?.all ?? []
    }

    /// Every row of `tree`, whose nodes it adds.
    private mutating func follow<Row: TreeRow>(
        _ tree: StoredTree<Row>,
        in space: borrowing ObjectSpace<SimulatedMedium>
    ) async throws -> [Row] {
        var rows: [Row] = []
        var left: [(StoredLink, TreePosition<Row.Key>)] = tree.root.map { [($0, .root)] } ?? []

        while let (link, position) = left.popLast() {
            try await add(link, in: space)

            switch try await StoredTree<Row>.node(link, at: position, in: space) {
            case .leaf(let found):
                rows += found
            case .branch(let height, let children):
                for index in children.indices {
                    left.append((children[index].child, position.child(index, of: children, height: height)))
                }
            }
        }

        return rows
    }

    /// Adds the entries in the tree `root` and their values.
    private mutating func followEntries(
        _ root: StoredLink?,
        in space: borrowing ObjectSpace<SimulatedMedium>
    ) async throws {
        for entry in try await follow(StoredTree<EntryRow>(root: root), in: space) {
            try await add(entry.value, in: space)

            if entry.value.isLargeValue {
                let value = try LargeValue(try await space.object(of: entry.value))

                for row in try await follow(value.chunks, in: space) {
                    try await add(row.chunk, in: space)
                }
            } else {
                try await followLinks(of: entry.value, in: space)
            }
        }
    }

    /// Adds every value that the value of `link` leads to, which no entry may stand for any more.
    private mutating func followLinks(
        of link: StoredLink,
        in space: borrowing ObjectSpace<SimulatedMedium>
    ) async throws {
        var left = [link]

        while let link = left.popLast() {
            guard link.places.primary.hasLinks else {
                continue
            }

            for linked in try await space.walkedObject(of: link).links {
                try await add(linked, in: space)
                left.append(linked)
            }
        }
    }

    /// Adds the blocks of the version of the map `place` that `entry` stands for, and of those under it.
    private mutating func followMap(_ entry: MapEntry, at place: MapPlace, on medium: SimulatedMedium) async throws {
        guard let slot = entry.slot else {
            return
        }

        let map = try await medium.allocationMap(entry, at: place, in: layout)
        add(layout.mapBlocks(place, slot: slot))

        guard place.level > 0 else {
            return
        }

        for position in 0..<map.childCount {
            let child = place.child(position)
            try await followMap(try map.entry(of: child, in: layout), at: child, on: medium)
        }
    }

    /// Adds both blocks of `copies`.
    private mutating func add(_ copies: BlockPair) {
        self.copies.append(copies)
        blocks.formUnion([copies.primary, copies.mirror])
    }

    /// Adds the blocks of every copy of `link`'s object, or of its pieces and both lists of them.
    private mutating func add(_ link: StoredLink, in space: borrowing ObjectSpace<SimulatedMedium>) async throws {
        let isFragmented = link.places.primary.isFragmented

        if let mirror = link.places.mirror, !blocks.contains(link.places.primary.block) {
            copies.append(BlockPair(primary: link.places.primary.block, mirror: mirror.block))

            if !isFragmented {
                mirroredLinks.append(link.places)
            }
        }

        for run in link.places.copies.map({ $0.blocks }) + (isFragmented ? try await space.runs(of: link) : []) {
            blocks.formUnion(run)
            poolBlocks.formUnion(run)
        }
    }
}
