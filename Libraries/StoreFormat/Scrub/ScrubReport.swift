/// What a scrub found in a store, and what it wrote again.
///
/// Plain data, so that it travels inside a message. It names blocks, and nothing that lies in them.
public struct ScrubReport: BitwiseCopyable, Equatable, Sendable {
    /// How many objects, maps and publications were read.
    public internal(set) var objectCount = 0

    /// How many blocks were read for that, each copy's counted.
    public internal(set) var blockCount = 0

    /// How many copies were not whole while the other one was.
    public internal(set) var badCopyCount = 0

    /// How many of those are whole again.
    public internal(set) var repairedCopyCount = 0

    /// How many objects, maps and publications have no whole copy. What only they lead to was not read.
    public internal(set) var lostCount = 0

    /// How many times a part of the store was passed over because an allocation map on the way to it could not be
    /// read. That map was whole when the scrub came to it, or is counted as lost.
    public internal(set) var skippedCount = 0

    /// How many blocks the maps say are free though something lies there.
    public internal(set) var freeInUseCount = 0

    /// The block of the first bad copy, counted from the store's first; nil when there was none.
    public internal(set) var firstBadBlock: Int?

    /// The first block of the first object that is lost; nil when none is.
    public internal(set) var firstLostBlock: Int?

    /// Whether the scrub came to its end. One that did not says nothing of what it did not read.
    public internal(set) var isComplete = false

    /// Whether all of the store was read, and all of it is whole now.
    public var isStoreWhole: Bool {
        isComplete && badCopyCount == repairedCopyCount && lostCount == 0 && skippedCount == 0
            && freeInUseCount == 0
    }

    /// The report of a scrub that read nothing yet.
    public init() {}

    /// Notes that the copy in `block` is not whole, and the other one is.
    mutating func noteBadCopy(at block: Int) {
        badCopyCount += 1
        firstBadBlock = firstBadBlock ?? block
    }

    /// Notes that what lies from `block` on has no whole copy.
    mutating func noteLoss(at block: Int) {
        lostCount += 1
        firstLostBlock = firstLostBlock ?? block
    }
}
