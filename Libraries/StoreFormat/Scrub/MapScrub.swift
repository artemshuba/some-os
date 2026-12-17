import _Concurrency

/// Where a scrub is in a store's allocation maps: it reads the top one first, then each level under it.
///
/// Both publications' versions are read, each only once when they are the same. Commits may come between two
/// steps: each step reads what the publications of its own time say.
struct MapScrub: Sendable {
    /// How many versions of maps one step reads, or one or two more.
    private static let stepVersionCount = 16

    /// The next map; nil after the last.
    private var place: MapPlace?

    /// The maps of the store of `layout`, from the top one on.
    init(of layout: StoreLayout) {
        place = layout.topMap
    }

    /// Reads both copies of each map from the top one, of which a publication says `top`, down to the one that has
    /// `block`: a few, however large the store is.
    ///
    /// - Throws: ``StoreFailure/medium`` when a parent cannot be read, or ``StoreFailure/notKept`` when damaged.
    static func examinePath<Medium: StoreMedium & ~Copyable>(
        to block: Int,
        under top: MapEntry,
        in space: borrowing ObjectSpace<Medium>,
        _ report: inout ScrubReport
    ) async throws(StoreFailure) {
        let layout = space.layout
        let zone = block / StoreLayout.zoneBlockCount
        var entry = top
        try await examine([top], at: layout.topMap, in: space, &report)

        for level in stride(from: layout.topMap.level - 1, through: 0, by: -1) {
            let place = MapPlace(level: level, index: zone / layout.zones(underMapOfLevel: level))

            // A parent that passed its check may fail on this read. Formatting needs the entire path.
            do throws(StoreFailure) {
                let parent = try await space.medium.allocationMap(entry, at: place.parent, in: layout)
                entry = try parent.entry(of: place, in: layout)
            } catch .damaged {
                throw .notKept
            }

            try await examine([entry], at: place, in: space, &report)
        }
    }

    /// Reads the next maps that `tops`, what the publications say of the top one, lead to, and returns whether
    /// there are more.
    ///
    /// - Throws: ``StoreFailure/medium`` when the medium does nothing any more.
    mutating func step<Medium: StoreMedium & ~Copyable>(
        under tops: [MapEntry],
        in space: borrowing ObjectSpace<Medium>,
        _ report: inout ScrubReport
    ) async throws(StoreFailure) -> Bool {
        guard let first = place else {
            return false
        }

        guard first != space.layout.topMap else {
            try await Self.examine(tops, at: first, in: space, &report)
            place = Self.place(after: first, in: space.layout)
            return place != nil
        }

        var parents: [AllocationMap] = []

        for top in tops {
            if let parent = try await Self.version(of: first.parent, under: top, in: space, &report) {
                parents.append(parent)
            }
        }

        var versionCount = 0

        while let next = place, next.level == first.level, next.parent == first.parent,
            versionCount < Self.stepVersionCount
        {
            let entries = parents.compactMap { try? $0.entry(of: next, in: space.layout) }
            versionCount += try await Self.examine(entries, at: next, in: space, &report)
            place = Self.place(after: next, in: space.layout)
        }

        return place != nil
    }

    /// The map after `place`: the next of its level, or the first of the one below; nil after the last zone's.
    private static func place(after place: MapPlace, in layout: StoreLayout) -> MapPlace? {
        if place.index + 1 < layout.levelCounts[place.level] {
            return MapPlace(level: place.level, index: place.index + 1)
        }

        return place.level > 0 ? MapPlace(level: place.level - 1, index: 0) : nil
    }

    /// The version of the map `place` that `top` leads to; nil, which is noted, when one on the way cannot be read.
    /// It may have been whole when the scrub came to it.
    private static func version<Medium: StoreMedium & ~Copyable>(
        of place: MapPlace,
        under top: MapEntry,
        in space: borrowing ObjectSpace<Medium>,
        _ report: inout ScrubReport
    ) async throws(StoreFailure) -> AllocationMap? {
        let layout = space.layout

        do throws(StoreFailure) {
            var version = try await space.medium.allocationMap(top, at: layout.topMap, in: layout)

            for level in stride(from: layout.topMap.level - 1, through: place.level, by: -1) {
                let next = MapPlace(
                    level: level, index: place.index / layout.zones(underMapOfLevel: level - place.level))
                let entry = try version.entry(of: next, in: layout)
                version = try await space.medium.allocationMap(entry, at: next, in: layout)
            }

            return version
        } catch {
            try await space.checkMedium(after: error)
            report.skippedCount += 1
            return nil
        }
    }

    /// Reads both copies of each version of the map `place` that `entries` stand for, and returns how many
    /// versions that were.
    @discardableResult
    private static func examine<Medium: StoreMedium & ~Copyable>(
        _ entries: [MapEntry],
        at place: MapPlace,
        in space: borrowing ObjectSpace<Medium>,
        _ report: inout ScrubReport
    ) async throws(StoreFailure) -> Int {
        let layout = space.layout
        var examined: [MapEntry] = []

        for entry in entries where !examined.contains(entry) {
            guard case .written(let slot, let freeBlockCount, let digest) = entry else {
                continue
            }

            let blocks = layout.mapBlocks(place, slot: slot)
            var map: AllocationMap?
            examined.append(entry)
            report.objectCount += 1

            let isWhole = try await space.examineCopies(at: blocks, repairing: true, &report) { bytes in
                guard SHA256.digest(of: bytes) == digest else {
                    return false
                }

                map = try? AllocationMap(bytes, at: place, in: layout)
                return true
            }

            // Its bytes are the ones that were written, and what was written makes no sense.
            if isWhole && map?.freeBlockCount(in: layout) != freeBlockCount {
                report.noteLoss(at: blocks.primary)
            }
        }

        return examined.count
    }
}
