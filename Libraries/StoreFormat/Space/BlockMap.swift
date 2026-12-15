import _Concurrency

/// Which blocks of a store are free: its allocation maps, read as they are needed, and what was taken
/// since the last publication.
///
/// A block is freed by nothing but a walk over everything the store reaches, which did not come to it. One
/// that was taken for something that did not come to be stays taken until then.
struct BlockMap: Sendable {
    /// Which end of a pair of copies a block is for: each has its own place to look first, so that the
    /// copies lie apart.
    enum Side {
        case primary
        case mirror
    }

    /// How many maps stay in memory that nothing was taken from: enough for both sides' paths.
    private static let keptMapCount = 16

    /// How many zones with enough free blocks are looked at for a run of them, before an object goes in pieces.
    private static let searchedZoneCount = 8

    /// How many free blocks the store has, counting what was taken since the last publication.
    private(set) var freeBlockCount: Int

    /// Where everything lies.
    private let layout: StoreLayout

    /// What the current publication says of the top map.
    private var currentTop: MapEntry

    /// What the one before that says of it.
    private var previousTop: MapEntry

    /// The maps in memory, by their numbers.
    private var loaded: [Int: LoadedMap] = [:]

    /// The zone to look in first for a first copy.
    private var primaryZone: Int

    /// The zone to look in first for a second copy.
    private var mirrorZone: Int

    /// How many zones something was taken from since the last publication.
    var changedZoneCount: Int {
        loaded.values.reduce(0) { $0 + ($1.isChanged && $1.map.place.level == 0 ? 1 : 0) }
    }

    /// The free blocks of the store of `layout` whose publication says `current` of the top map, and whose
    /// publication before that says `previous`.
    ///
    /// Second copies start half the store away from the first ones, unless `keepsCopiesTogether`.
    init(
        layout: StoreLayout,
        current: MapEntry,
        previous: MapEntry,
        keepsCopiesTogether: Bool = false
    ) {
        self.layout = layout
        currentTop = current
        previousTop = previous
        freeBlockCount = current.freeBlockCount(of: layout.topMap, in: layout)
        primaryZone = layout.pool.lowerBound / StoreLayout.zoneBlockCount
        mirrorZone = keepsCopiesTogether ? primaryZone : layout.zoneCount / 2
    }

    // MARK: - Taking blocks

    /// Takes a free block for `side`, and returns it.
    ///
    /// - Throws: ``StoreFailure/full(needing:)`` when there is none, ``StoreFailure/medium`` and
    ///   ``StoreFailure/damaged(block:)`` when a map could not be read. Nothing was taken then.
    mutating func takeBlock<Medium: StoreMedium & ~Copyable>(
        for side: Side,
        on medium: borrowing Medium
    ) async throws(StoreFailure) -> Int {
        let start = side == .primary ? primaryZone : mirrorZone

        guard let zone = try await zone(from: start, for: 1, on: medium),
            let runs = try await freeRuns(of: 1, inZone: zone, on: medium)
        else {
            throw .full(needing: 1)
        }

        switch side {
        case .primary: primaryZone = zone
        case .mirror: mirrorZone = zone
        }

        try await take(runs[0], on: medium)
        return runs[0].lowerBound
    }

    /// Takes `count` free blocks of one zone, and returns them in their order: one run, or when none so long
    /// was found, several, none of which is as long.
    ///
    /// The next search goes on from where this one ended, so an object that went in pieces does not keep the
    /// ones after it from finding a run further on.
    ///
    /// - Throws: ``StoreFailure/full(needing:)`` when fewer than `reserve` would be left, the two blocks counted
    ///   that the list of several runs takes, and when no zone has `count` free; ``StoreFailure/medium`` and
    ///   ``StoreFailure/damaged(block:)`` when a map could not be read. Nothing was taken then.
    mutating func takeRuns<Medium: StoreMedium & ~Copyable>(
        of count: Int,
        leaving reserve: Int,
        on medium: borrowing Medium
    ) async throws(StoreFailure) -> [Range<Int>] {
        // A store with its reserves free has far more in some zone than any object takes.
        guard let zone = try await zone(from: primaryZone, for: count, on: medium),
            let runs = try await freeRuns(of: count, inZone: zone, on: medium)
        else {
            throw .full(needing: freeBlockCount + count)
        }

        let needed = count + (runs.count > 1 ? FragmentDescriptor.copyCount : 0) + reserve

        guard needed <= freeBlockCount else {
            throw .full(needing: needed)
        }

        primaryZone = zone

        for run in runs {
            try await take(run, on: medium)
        }

        return runs
    }

    /// Takes the blocks of `range`, which lie in one zone and are free.
    ///
    /// - Throws: What reading a map throws.
    mutating func take<Medium: StoreMedium & ~Copyable>(
        _ range: Range<Int>,
        on medium: borrowing Medium
    ) async throws(StoreFailure) {
        let zone = range.lowerBound / StoreLayout.zoneBlockCount
        let first = zone * StoreLayout.zoneBlockCount
        let place = MapPlace(level: 0, index: zone)
        var found = try await map(place, on: medium)
        found.map.occupy(range.lowerBound - first..<range.upperBound - first)
        found.freeBlockCount -= range.count
        found.isChanged = true
        loaded[layout.mapNumber(place)] = found
        freeBlockCount -= range.count
        try await add(-range.count, toFreeUnder: place, on: medium)
    }

    /// `count` free blocks of the zone `zone` in as few runs as there are, or nearly; nil when it has fewer.
    private mutating func freeRuns<Medium: StoreMedium & ~Copyable>(
        of count: Int,
        inZone zone: Int,
        on medium: borrowing Medium
    ) async throws(StoreFailure) -> [Range<Int>]? {
        let first = zone * StoreLayout.zoneBlockCount
        let found = try await map(MapPlace(level: 0, index: zone), on: medium)
        return found.map.freeRuns(of: count)?.map { first + $0.lowerBound..<first + $0.upperBound }
    }

    /// The zone to take `count` blocks from: the first from `start` on, and then from the store's first, that has
    /// them free one after another. When several had them scattered, the last of those; nil when none has as many.
    private mutating func zone<Medium: StoreMedium & ~Copyable>(
        from start: Int,
        for count: Int,
        on medium: borrowing Medium
    ) async throws(StoreFailure) -> Int? {
        var scattered: Int?
        var searchedCount = 0

        for zones in [start..<layout.zoneCount, 0..<start] {
            var first = zones.lowerBound

            while searchedCount < Self.searchedZoneCount,
                let zone = try await zone(in: first..<zones.upperBound, holding: count, on: medium)
            {
                if try await map(MapPlace(level: 0, index: zone), on: medium).map.freeRun(of: count) != nil {
                    return zone
                }

                scattered = zone
                searchedCount += 1
                first = zone + 1
            }
        }

        return scattered
    }

    /// Counts `change` more free blocks under every map above `place`.
    private mutating func add<Medium: StoreMedium & ~Copyable>(
        _ change: Int,
        toFreeUnder place: MapPlace,
        on medium: borrowing Medium
    ) async throws(StoreFailure) {
        var place = place

        while place != layout.topMap {
            var above = try await map(place.parent, on: medium)
            above.childFreeBlockCounts[place.positionInParent] += change
            above.freeBlockCount += change
            above.isChanged = true
            place = place.parent
            loaded[layout.mapNumber(place)] = above
        }
    }

    /// The first zone of `zones` that has `count` blocks free, one after another or not; nil when none has.
    ///
    /// The counts above the zones let it pass over a hundred zones, or ten thousand, at a time.
    private mutating func zone<Medium: StoreMedium & ~Copyable>(
        in zones: Range<Int>,
        holding count: Int,
        on medium: borrowing Medium
    ) async throws(StoreFailure) -> Int? {
        var zone = zones.lowerBound
        forgetUnchangedMaps()

        guard freeBlockCount >= count else {
            return nil
        }

        search: while zone < zones.upperBound {
            for level in stride(from: layout.topMap.level, to: 0, by: -1) {
                let zonesUnderChild = layout.zones(underMapOfLevel: level - 1)
                let above = try await map(
                    MapPlace(level: level, index: zone / (zonesUnderChild * StoreLayout.mapFanout)), on: medium)

                guard above.childFreeBlockCounts[zone / zonesUnderChild % StoreLayout.mapFanout] >= count else {
                    zone = (zone / zonesUnderChild + 1) * zonesUnderChild
                    continue search
                }
            }

            return zone
        }

        return nil
    }

    /// Whether the block `block` is in use.
    ///
    /// - Throws: What reading a map throws.
    mutating func isTaken<Medium: StoreMedium & ~Copyable>(
        _ block: Int,
        on medium: borrowing Medium
    ) async throws(StoreFailure) -> Bool {
        let zone = MapPlace(level: 0, index: block / StoreLayout.zoneBlockCount)
        return try await map(zone, on: medium).map.isOccupied(block % StoreLayout.zoneBlockCount)
    }

    // MARK: - Freeing blocks

    /// Frees every block of the zone of `marks` in which nothing was found, and returns how many that are.
    /// They may be taken once the next publication is durable.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` when something was found in a block that is free, and what
    ///   reading a map throws. Nothing was freed then.
    mutating func free<Medium: StoreMedium & ~Copyable>(
        allBut marks: MarkPage,
        on medium: borrowing Medium
    ) async throws(StoreFailure) -> Int {
        forgetUnchangedMaps()
        let place = MapPlace(level: 0, index: marks.zone)
        var found = try await map(place, on: medium)

        do {
            try found.map.release(allBut: marks.occupied, in: layout)
        } catch {
            throw .damaged(block: layout.mapBlocks(place, slot: found.current.slot ?? 0).primary)
        }

        let count = found.map.zoneFreeBlockCount - found.freeBlockCount

        guard count > 0 else {
            return 0
        }

        found.freeBlockCount += count
        found.isChanged = true
        loaded[layout.mapNumber(place)] = found
        freeBlockCount += count
        try await add(count, toFreeUnder: place, on: medium)
        return count
    }

    // MARK: - Maps in memory

    /// The map `place`, read when it is not in memory.
    private mutating func map<Medium: StoreMedium & ~Copyable>(
        _ place: MapPlace,
        on medium: borrowing Medium
    ) async throws(StoreFailure) -> LoadedMap {
        let number = layout.mapNumber(place)

        if let found = loaded[number] {
            return found
        }

        var current = currentTop
        var previous = previousTop

        if place != layout.topMap {
            let above = try await map(place.parent, on: medium)
            current = try above.map.entry(of: place, in: layout)
            previous = current

            // The version before may have had another entry for this map, and its slot is not free yet.
            if above.previous != above.current {
                let version = try await medium.allocationMap(above.previous, at: place.parent, in: layout)
                previous = try version.entry(of: place, in: layout)
            }
        }

        let version = try await medium.allocationMap(current, at: place, in: layout)
        var found = LoadedMap(
            map: version, freeBlockCount: current.freeBlockCount(of: place, in: layout), current: current,
            previous: previous)

        if place.level > 0 {
            for position in 0..<version.childCount {
                let child = place.child(position)
                let entry = try version.entry(of: child, in: layout)
                found.childFreeBlockCounts.append(entry.freeBlockCount(of: child, in: layout))
            }
        }

        let counted = place.level == 0 ? version.zoneFreeBlockCount : found.childFreeBlockCounts.reduce(0, +)

        guard counted == found.freeBlockCount else {
            throw .damaged(block: layout.mapBlocks(place, slot: current.slot ?? 0).primary)
        }

        loaded[number] = found
        return found
    }

    /// Lets the maps go that nothing was taken from, once there are many.
    private mutating func forgetUnchangedMaps() {
        if loaded.count > Self.keptMapCount {
            loaded = loaded.filter { $0.value.isChanged }
        }
    }

    // MARK: - Publishing

    /// Writes the next version of every map something was taken from, each into the slot that neither
    /// publication uses, and returns what the next one says of the top map.
    ///
    /// - Throws: ``StoreFailure/medium``.
    mutating func write<Medium: StoreMedium & ~Copyable>(
        to medium: borrowing Medium
    ) async throws(StoreFailure) -> MapEntry {
        var top = currentTop

        // Each level's entries go into the one above before that is written: the order of the numbers.
        for number in loaded.keys.sorted() {
            guard var changed = loaded[number], changed.isChanged else {
                continue
            }

            let place = changed.map.place
            let slot = changed.unusedSlot
            let entry = MapEntry.written(
                slot: slot, freeBlockCount: changed.freeBlockCount, digest: changed.map.digest)
            let block = try medium.makeBlock(holding: changed.map.bytes)
            try await medium.writeCopies(block, at: layout.mapBlocks(place, slot: slot))

            changed.previous = changed.current
            changed.current = entry
            loaded[number] = changed

            if place == layout.topMap {
                top = entry
            } else {
                loaded[layout.mapNumber(place.parent)]?.map.setEntry(place.positionInParent, to: entry)
            }
        }

        return top
    }

    /// Takes what ``write(to:)`` wrote as published, `top` being what it returned.
    mutating func settle(_ top: MapEntry) {
        previousTop = currentTop
        currentTop = top

        for number in loaded.keys {
            guard var map = loaded[number] else {
                continue
            }

            if !map.isChanged {
                map.previous = map.current
            }

            map.isChanged = false
            loaded[number] = map
        }
    }
}
