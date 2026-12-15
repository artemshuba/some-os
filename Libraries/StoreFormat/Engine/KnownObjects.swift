/// The objects a client was shown, and where they lie: all that it may link to.
///
/// A digest alone opens nothing. What is here was reached from the client's own entries, or stored by
/// it, so a name that was guessed is not among them. Two equal objects may lie in a store; the one that
/// was shown first stays the one meant.
public struct KnownObjects: Sendable {
    /// The most objects there may be.
    private let limit: Int

    /// Where each lies.
    private var places: [Digest: LocationPair] = [:]

    /// How many there are.
    public var count: Int { places.count }

    /// Whether there are as many as there may be.
    public var isFull: Bool { places.count >= limit }

    /// No objects yet, and at most `limit`.
    public init(limit: Int) {
        self.limit = limit
    }

    /// The object of `digest` and its place; nil when the client was not shown it.
    public subscript(digest: Digest) -> StoredLink? {
        places[digest].map { StoredLink(digest: digest, places: $0) }
    }

    /// Adds the objects of `links`, all of them, or none when there would be too many; returns whether
    /// they are there.
    public mutating func admit(_ links: [StoredLink]) -> Bool {
        var added: [Digest] = []

        for link in links where places[link.digest] == nil {
            guard !isFull else {
                for digest in added {
                    places[digest] = nil
                }

                return false
            }

            places[link.digest] = link.places
            added.append(link.digest)
        }

        return true
    }
}
