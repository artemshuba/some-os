import StoreFormat

/// What one session keeps from being freed while it is open, as the store's engine knows it.
///
/// Everything a session can reach is under the entries it reads, or under those it read before with
/// something in them it was shown, or was stored by it. Each of these is pinned before another task uses the
/// engine, so there is no moment at which room is made and the session's objects are nobody's.
struct SessionHold: Sendable {
    /// How many changes the store had seen when the session opened, as ``Housekeeping/changeCount`` counts.
    let openedAfter: UInt64

    /// Who pins the entries it reads now.
    private var entries: PinHolder

    /// Who pins the large values that its transaction changed.
    private var drafts: PinHolder

    /// Who pins the rest.
    private let others: PinHolder

    /// The hold of a session on `entries`, in `engine`'s store after `changeCount` changes.
    init(
        on entries: StoredLink?, in engine: inout StoreEngine<DiskMedium>, after changeCount: UInt64
    ) {
        openedAfter = changeCount
        others = engine.makePinHolder()
        drafts = engine.makePinHolder()
        self.entries = engine.makePinHolder()

        if let entries {
            engine.pin(entries, for: self.entries)
        }
    }

    /// Keeps the object of `link`, which the session stored.
    func keep(_ link: StoredLink, in engine: inout StoreEngine<DiskMedium>) {
        engine.pin(link, for: others)
    }

    /// Keeps the large value `new`, which the session made of `old`, in place of that one; only lets `old` go
    /// when `new` is nil.
    func replace(_ old: LargeValue, with new: LargeValue?, in engine: inout StoreEngine<DiskMedium>) {
        engine.replacePin(of: old, with: new, for: drafts)
    }

    /// Has the session read `entries` from now on, with no changes to them. It keeps `before`, which it read
    /// until now, when it was shown something in them; nil says that it was not.
    mutating func move(
        to entries: StoredLink?, keeping before: StoredLink?, in engine: inout StoreEngine<DiskMedium>
    ) {
        if let before {
            engine.pin(before, for: others)
        }

        let next = engine.makePinHolder()

        if let entries {
            engine.pin(entries, for: next)
        }

        engine.release(self.entries)
        engine.release(drafts)
        self.entries = next
        drafts = engine.makePinHolder()
    }

    /// Lets everything go.
    func end(in engine: inout StoreEngine<DiskMedium>) {
        engine.release(entries)
        engine.release(drafts)
        engine.release(others)
    }
}
