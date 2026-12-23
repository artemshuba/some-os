import Store
import someOS

/// The right to the published site, which one client of the publisher works with at a time.
///
/// So the publisher takes one of the few sessions the storage domain keeps, and a client that comes meanwhile is
/// told so at once.
actor PublisherDesk {
    /// Where the right comes from at each life of the storage domain.
    private let rights: PublisherRights

    /// The right at the current life; nil when there is none.
    private var collection: SiteCollection?

    /// Whether a client works with it.
    private var isTaken = false

    /// The desk for the store that the rights from `rights` lead to.
    init(rights: consuming PublisherRights) {
        self.rights = rights
    }

    // MARK: - The right to the store

    /// Waits for the first right, so that the first client finds it.
    func start() async {
        await receiveRight()
    }

    /// Takes each right that comes in place of the last, until no other will.
    func follow() async {
        while await receiveRight() {}

        collection = nil
    }

    /// Waits for the next right. Returns false when none will come.
    @discardableResult
    private func receiveRight() async -> Bool {
        guard let right = try? await rights.receive() else {
            return false
        }

        collection = SiteCollection(Store(right))
        return true
    }

    // MARK: - Clients

    /// The site, for the one client that works on it until ``giveBack()``.
    func take() throws(PublisherError) -> SiteCollection {
        guard !isTaken else {
            throw .refused(.busy)
        }

        guard let collection else {
            throw .refused(.unavailable)
        }

        isTaken = true
        return collection
    }

    /// Lets the next client work on the site.
    func giveBack() {
        isTaken = false
    }
}
