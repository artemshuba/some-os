import Store

/// The right to the published site at one life of the storage domain.
///
/// A class: a session that works on it keeps it while the next life's comes.
final class SiteCollection: Sendable {
    /// The collection of the site.
    let store: Store

    /// The collection that `store` is a right to.
    init(_ store: consuming Store) {
        self.store = store
    }

    /// Waits for the room that `error` says the store is making. What was refused may be asked again then.
    ///
    /// - Throws: `error` when it says something else, and ``StoreError/full`` when there will be no room.
    func waitForRoom(after error: StoreError) async throws(StoreError) {
        guard case .reclaiming(let ticket) = error else {
            throw error
        }

        try await store.waitForSpace(ticket)
    }
}
