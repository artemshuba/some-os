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
