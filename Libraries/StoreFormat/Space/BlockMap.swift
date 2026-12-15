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

    /// Takes `count` free blocks one after another for `side`, and returns the first.
    ///
    /// - Throws: ``StoreFailure/full(needing:)`` when there are none, ``StoreFailure/medium`` and
    ///   ``StoreFailure/damaged(block:)`` when a map could not be read. Nothing was taken then.
    mutating func take<Medium: StoreMedium & ~Copyable>(
        _ count: Int,
        for side: Side,
        on medium: borrowing Medium
    ) async throws(StoreFailure) -> Int {
        let start = side == .primary ? primaryZone : mirrorZone

        // From where the last ones were found to the end, then from the beginning.
        for zones in [start..<layout.zoneCount, 0..<start] {
            var first = zones.lowerBound

            while let zone = try await zone(in: first..<zones.upperBound, holding: count, on: medium) {
                if let block = try await take(count, inZone: zone, on: medium) {
                    switch side {
                    case .primary: primaryZone = zone
                    case .mirror: mirrorZone = zone
                    }

                    return block
                }

                first = zone + 1
            }
        }

        // So many may be free, and not one after another.
        throw .full(needing: freeBlockCount + count)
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

    /// Takes the first `count` free blocks one after another of `zone`; nil when it has no such run.
    private mutating func take<Medium: StoreMedium & ~Copyable>(
        _ count: Int,
        inZone zone: Int,
        on medium: borrowing Medium
    ) async throws(StoreFailure) -> Int? {
        let found = try await map(MapPlace(level: 0, index: zone), on: medium)

        guard let run = found.map.freeRun(of: count) else {
            return nil
        }

        let first = zone * StoreLayout.zoneBlockCount + run.lowerBound
        try await take(first..<first + count, on: medium)
        return first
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
            current = try Self.entry(of: place, in: above.map, layout)
            previous = current

            // The version before may have had another entry for this map, and its slot is not free yet.
            if above.previous != above.current {
                let version = try await version(above.previous, of: place.parent, on: medium)
                previous = try Self.entry(of: place, in: version, layout)
            }
        }

        let version = try await version(current, of: place, on: medium)
        var found = LoadedMap(
            map: version, freeBlockCount: current.freeBlockCount(of: place, in: layout), current: current,
            previous: previous)

        if place.level > 0 {
            for position in 0..<version.childCount {
                let child = place.child(position)
                let entry = try Self.entry(of: child, in: version, layout)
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

    /// The version of the map `place` that `entry` stands for.
    private func version<Medium: StoreMedium & ~Copyable>(
        _ entry: MapEntry,
        of place: MapPlace,
        on medium: borrowing Medium
    ) async throws(StoreFailure) -> AllocationMap {
        guard case .written(let slot, _, let digest) = entry else {
            return AllocationMap(initial: place, in: layout)
        }

        let blocks = layout.mapBlocks(place, slot: slot)
        let buffer = try await medium.readCopy(at: blocks) { SHA256.digest(of: $0) == digest }

        do {
            return try buffer.withBytes { bytes throws(ObjectError) in
                try AllocationMap(bytes, at: place, in: layout)
            }
        } catch {
            throw .damaged(block: blocks.primary)
        }
    }

    /// What `above` says of the map `place` under it.
    private static func entry(
        of place: MapPlace,
        in above: AllocationMap,
        _ layout: StoreLayout
    ) throws(StoreFailure) -> MapEntry {
        do {
            return try above.entry(place.positionInParent)
        } catch {
            throw .damaged(block: layout.mapBlocks(above.place, slot: 0).primary)
        }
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
