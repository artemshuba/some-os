import _Concurrency

/// Reading a store's allocation maps.
extension StoreMedium where Self: ~Copyable {
    /// The version of the map `place` that `entry` stands for, in a store laid out as `layout` says.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)`` when neither copy is it, and ``StoreFailure/medium``.
    func allocationMap(
        _ entry: MapEntry,
        at place: MapPlace,
        in layout: StoreLayout
    ) async throws(StoreFailure) -> AllocationMap {
        guard case .written(let slot, _, let digest) = entry else {
            return AllocationMap(initial: place, in: layout)
        }

        let blocks = layout.mapBlocks(place, slot: slot)
        let buffer = try await readCopy(at: blocks) { SHA256.digest(of: $0) == digest }

        do {
            return try buffer.withBytes { bytes throws(ObjectError) in
                try AllocationMap(bytes, at: place, in: layout)
            }
        } catch {
            throw .damaged(block: blocks.primary)
        }
    }
}

/// What a map says of those under it.
extension AllocationMap {
    /// What this map says of the map `place` right under it, in a store laid out as `layout` says.
    ///
    /// - Throws: ``StoreFailure/damaged(block:)``.
    func entry(of place: MapPlace, in layout: StoreLayout) throws(StoreFailure) -> MapEntry {
        do {
            return try entry(place.positionInParent)
        } catch {
            throw .damaged(block: layout.mapBlocks(self.place, slot: 0).primary)
        }
    }

    /// How many blocks are free under this map, as its own bits or entries say; nil when an entry is none.
    func freeBlockCount(in layout: StoreLayout) -> Int? {
        guard place.level > 0 else {
            return zoneFreeBlockCount
        }

        var count = 0

        for position in 0..<childCount {
            guard let entry = try? entry(position) else {
                return nil
            }

            count += entry.freeBlockCount(of: place.child(position), in: layout)
        }

        return count
    }
}
