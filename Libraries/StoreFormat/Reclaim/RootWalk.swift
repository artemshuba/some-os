import _Concurrency

/// A walk from several roots, one after another, and then from everything the open sessions pin.
struct RootWalk: Sendable {
    /// One root.
    struct Root: Equatable, Sendable {
        /// The object.
        let link: StoredLink

        /// What it is.
        let kind: ObjectKind
    }

    /// The walk.
    private(set) var walk: StoreWalk

    /// The roots left, the next one last.
    private var roots: [Root]

    /// Where it is in the pins.
    private var position = Pins.Position()

    /// The walk `walk` from `roots`.
    init(_ walk: StoreWalk, from roots: [Root]) {
        self.walk = walk
        self.roots = roots.reversed()
    }

    /// The roots of everything `publication` leads to; those of the state before its last commit among
    /// them.
    static func roots(of publication: Publication) -> [Root] {
        var roots = [Root(link: publication.state.heads, kind: .heads)]

        if let previous = publication.previousState {
            roots.append(Root(link: previous.heads, kind: .heads))
        }

        if let histories = publication.histories {
            roots.append(Root(link: histories, kind: .histories))
        }

        return roots
    }

    /// Goes on with the walk, and returns whether there is more to do.
    ///
    /// - Throws: What ``StoreWalk/step(in:)`` throws.
    mutating func step<Medium: StoreMedium & ~Copyable>(
        pins: Pins,
        in space: inout ObjectSpace<Medium>
    ) async throws(StoreFailure) -> Bool {
        guard walk.isDone else {
            try await walk.step(in: &space)
            return true
        }

        if let root = roots.popLast() {
            try await walk.begin(at: root.link, as: root.kind, in: &space)
            return true
        }

        if let link = pins.next(after: &position) {
            try await walk.begin(at: link, as: nil, in: &space)
            return true
        }

        return false
    }
}
