import _Concurrency

/// Committing a collection's new entries: its new revision and the root that names it, on top of the
/// log's appends and its publication.
extension StoreLog where Medium: ~Copyable {
    /// The newest revision of the collection `name`; nil when nothing was ever committed to it.
    ///
    /// - Throws: What ``value(of:as:)`` throws.
    public func collection(_ name: StoreName) async throws(StoreFailure) -> StoreCollection? {
        guard let digest = try await value(of: root, as: StoreRoot.self).collections[name] else {
            return nil
        }

        return try await value(of: digest, as: StoreCollection.self)
    }

    /// Revision `revision` of the collection `name`; nil for revision 0, the empty one before its first
    /// commit. Each revision names the one before it, so this reads every one from the newest back.
    ///
    /// - Throws: ``StoreFailure/noSuchRevision`` when the collection did not come to it, or the store does
    ///   not hold it any more, and what ``value(of:as:)`` throws.
    public func collection(
        _ name: StoreName,
        revision: UInt64
    ) async throws(StoreFailure) -> StoreCollection? {
        var found = try await collection(name)

        guard revision <= found?.revision ?? 0 else {
            throw .noSuchRevision
        }

        while let newer = found, newer.revision > revision {
            found = try await revisionBefore(newer)
        }

        return found
    }

    /// The revision before `newer`; nil when that is the first.
    private func revisionBefore(_ newer: StoreCollection) async throws(StoreFailure) -> StoreCollection? {
        guard let previous = newer.previous else {
            guard newer.revision == StoreCollection.firstRevision else {
                throw .refused(.damaged)
            }

            return nil
        }

        // No link leads to an older revision, so a store may let it go.
        guard blockCount(of: previous) != nil else {
            throw .noSuchRevision
        }

        let older = try await value(of: previous, as: StoreCollection.self)

        guard older.revision + 1 == newer.revision else {
            throw .refused(.damaged)
        }

        return older
    }

    /// Makes `entries` the next revision of the collection `name`, durably, and returns the revision.
    ///
    /// - Throws: What appending and publishing throw. When ``hasEnded`` is true after it, the commit may
    ///   have been done or not; otherwise the collection is as it was.
    public mutating func commit(
        _ entries: Directory,
        to name: StoreName
    ) async throws(StoreFailure) -> StoreCollection {
        var collections = try await value(of: root, as: StoreRoot.self).collections
        let previous = collections[name]
        var revision = StoreCollection.firstRevision

        if let previous {
            revision = try await value(of: previous, as: StoreCollection.self).revision + 1
        }

        let collection = StoreCollection(revision: revision, previous: previous, entries: entries)
        collections[name] = try await append(collection)
        try await publish(root: try await append(StoreRoot(collections: collections)))
        return collection
    }
}
