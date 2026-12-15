/// Where a cycle is that makes room in a store. Each part is there from its beginning to its end, one at a
/// time, in the order they are in here.
struct ReclaimCycle: Sendable {
    /// How much memory it may take.
    let limits: ReclaimLimits

    /// What it came to so far.
    var outcome = ReclaimOutcome()

    /// Choosing which older revisions stay.
    var selection: HistorySelection?

    /// Letting the others go.
    var pruning: HistoryPruning?

    /// Walking over everything that is left, after that was written down.
    var walk: RootWalk?

    /// Which zone's blocks are next to become free, where the walk found nothing.
    var sweptZone: Int?
}
