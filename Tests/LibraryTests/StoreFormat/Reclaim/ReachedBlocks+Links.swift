@testable import StoreFormat

/// Starting from what the library names.
extension ReachedBlocks {
    /// Everything that `links` lead to on `disk`.
    init(from links: [StoredLink], on disk: SimulatedBlocks) {
        self.init()

        for link in links {
            follow((link.places.primary.rawValue, link.places.mirror?.rawValue ?? 0), on: disk)
        }
    }

    /// Everything that the publications `publications` lead to on `disk`, and `links`.
    init(of publications: [Publication], and links: [StoredLink] = [], on disk: SimulatedBlocks) {
        let roots = publications.flatMap { [$0.state.heads, $0.previousState?.heads, $0.histories].compactMap { $0 } }
        self.init(from: roots + links, on: disk)
    }
}
