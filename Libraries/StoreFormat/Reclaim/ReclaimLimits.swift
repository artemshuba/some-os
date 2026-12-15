/// How much memory a cycle that makes room may take, whatever the store's size.
public struct ReclaimLimits: Sendable {
    /// How many zones' marks stay in memory, 8 KiB each. A store with no more zones than that keeps none
    /// on the disk.
    public var markPageCount = 4

    /// What the walks may take.
    var walk = StoreWalk.Limits()

    /// The limits of a cycle beside clients.
    public init() {}
}
