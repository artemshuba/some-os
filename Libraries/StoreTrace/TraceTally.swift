/// How much of what a trace is for came to pass: a run in which everything is refused shows nothing.
public struct TraceTally: Equatable, Sendable {
    /// How many steps were done.
    public internal(set) var stepCount = 0

    /// How many commits were answered.
    public internal(set) var commitCount = 0

    /// How many values were held against what they should be.
    public internal(set) var readCount = 0

    /// How many older revisions were read when everything was.
    public internal(set) var olderCount = 0

    /// How many steps found no room.
    public internal(set) var refusalCount = 0

    /// How many steps failed and changed nothing.
    public internal(set) var failureCount = 0

    /// How often the store was lost, the losses of power included.
    public internal(set) var lossCount = 0

    /// How many commits nobody was told of, and how many of these were done.
    public internal(set) var uncertainCount = 0
    public internal(set) var foundCount = 0

    /// Every number above.
    public var counts: [Int] {
        [
            stepCount, commitCount, readCount, olderCount, refusalCount, failureCount, lossCount, uncertainCount,
            foundCount,
        ]
    }

    /// Nothing yet.
    public init() {}

    /// Adds what `other` counted.
    public mutating func add(_ other: TraceTally) {
        stepCount += other.stepCount
        commitCount += other.commitCount
        readCount += other.readCount
        olderCount += other.olderCount
        refusalCount += other.refusalCount
        failureCount += other.failureCount
        lossCount += other.lossCount
        uncertainCount += other.uncertainCount
        foundCount += other.foundCount
    }
}
