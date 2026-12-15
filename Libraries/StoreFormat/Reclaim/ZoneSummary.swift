/// Which zones something was done in, in a page of memory at most, whatever the store's size.
///
/// In a store of up to 4 TiB each zone has its own bit. In a larger one a bit stands for a few zones
/// side by side, so it may name a zone nothing was done in, but never misses one.
struct ZoneSummary: Sendable {
    /// The most bits: a page of them.
    private static let maximumBitCount = 32_768

    /// The bits of a word.
    private static let wordBitCount = 64

    /// How many zones the store has.
    private let zoneCount: Int

    /// How many zones side by side one bit stands for.
    private let groupSize: Int

    /// A bit for each group.
    private var words: [UInt64]

    /// No zone of `zoneCount`.
    init(zoneCount: Int) {
        self.zoneCount = zoneCount
        groupSize = (zoneCount + Self.maximumBitCount - 1) / Self.maximumBitCount
        let bitCount = (zoneCount + groupSize - 1) / groupSize
        words = [UInt64](repeating: 0, count: (bitCount + Self.wordBitCount - 1) / Self.wordBitCount)
    }

    /// The zones that share a bit with `zone`, itself among them.
    func group(of zone: Int) -> Range<Int> {
        let first = zone / groupSize * groupSize
        return first..<min(zoneCount, first + groupSize)
    }

    /// Whether `zone` is among them.
    func contains(_ zone: Int) -> Bool {
        let bit = zone / groupSize
        return words[bit / Self.wordBitCount] & 1 << (bit % Self.wordBitCount) != 0
    }

    /// The first zone from `zone` on that is among them; nil when none is.
    func first(from zone: Int) -> Int? {
        guard zone < zoneCount else {
            return nil
        }

        if contains(zone) {
            return zone
        }

        var bit = zone / groupSize + 1

        while bit / Self.wordBitCount < words.count {
            let left = words[bit / Self.wordBitCount] >> (bit % Self.wordBitCount)

            guard left == 0 else {
                return (bit + left.trailingZeroBitCount) * groupSize
            }

            bit = (bit / Self.wordBitCount + 1) * Self.wordBitCount
        }

        return nil
    }

    /// Adds `zone`.
    mutating func insert(_ zone: Int) {
        let bit = zone / groupSize
        words[bit / Self.wordBitCount] |= 1 << (bit % Self.wordBitCount)
    }

    /// Takes all zones out.
    mutating func removeAll() {
        for index in words.indices {
            words[index] = 0
        }
    }
}
