/// Where a scrub of a store is. Each part is there from its beginning to its end, one at a time, in the order
/// they are in here.
struct StoreScrub: Sendable {
    /// How much memory it may take.
    let limits: ReclaimLimits

    /// What it found so far, without what ``walk`` did.
    var report = ScrubReport()

    /// Reading the allocation maps, once the publications were read.
    var maps: MapScrub?

    /// Walking over everything the publications and the open sessions lead to.
    var walk: RootWalk?

    /// Which zone is next whose map is held against what the walk found.
    var comparedZone: Int?

    /// What it found so far.
    var reportSoFar: ScrubReport { walk?.walk.report ?? report }
}
