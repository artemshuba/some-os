/// Which older revisions of a collection are kept as it grows: all of the last few, then fewer the
/// older they get, about as many between each age and twice that age.
///
/// Age is counted in revisions, also across those that are gone. A revision the rule lets go is let go
/// at every later head too, so thinning twice is thinning once.
struct AgeRule: IteratorProtocol, Sequence, Sendable {
    /// The most older revisions the rule keeps of any collection: the 15 youngest, and 8 for each of the 60
    /// doublings of the age that 64 bits count after them.
    static let maximumKeptCount = 495

    /// Every revision younger than this is kept.
    private static let keptWholeAge: UInt64 = 16

    /// From then on a revision is kept when its number is divisible by the largest power of two that goes
    /// this many times into its age.
    private static let bandShare: UInt64 = 8

    /// The newest revision, which is not an older one and is always kept.
    private let head: UInt64

    /// The revision last returned, or the head.
    private var last: UInt64

    /// The older revisions kept of a collection whose newest is `head`, the newest first.
    init(head: UInt64) {
        self.head = head
        last = head
    }

    /// The next older revision the rule keeps, whether the collection still has it or not; nil after the
    /// oldest.
    mutating func next() -> UInt64? {
        guard last > 1 else {
            return nil
        }

        var revision = last - 1

        // Rounding down makes it older, which may ask for a larger power of two.
        while revision > 0 {
            let remainder = revision % spacing(at: head - revision)

            guard remainder > 0 else {
                break
            }

            revision -= remainder
        }

        last = revision
        return revision > 0 ? revision : nil
    }

    /// How far apart the revisions of age `age` are that are kept.
    private func spacing(at age: UInt64) -> UInt64 {
        guard age >= Self.keptWholeAge else {
            return 1
        }

        return 1 << UInt64(UInt64.bitWidth - 1 - (age / Self.bandShare).leadingZeroBitCount)
    }
}
