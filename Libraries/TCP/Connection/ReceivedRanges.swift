/// Which bytes past a gap have come, as ranges counted from the first byte that has not.
///
/// The ranges stand in order, and neither overlap nor touch.
struct ReceivedRanges {
    /// The most ranges remembered.
    private let capacity: Int

    private var ranges: [Range<Int>] = []

    /// Whether nothing past a gap has come.
    var isEmpty: Bool { ranges.isEmpty }

    /// How far the last range reaches, or zero when there is none.
    var end: Int { ranges.last?.upperBound ?? 0 }

    /// No range, with room for `capacity` of them.
    init(capacity: Int) {
        self.capacity = capacity
        ranges.reserveCapacity(capacity)
    }

    /// Remembers `range`, joined with those it overlaps or touches. Returns false, and remembers
    /// nothing, when it stands alone and there is no room for another.
    mutating func insert(_ range: Range<Int>) -> Bool {
        let first = ranges.firstIndex { $0.upperBound >= range.lowerBound } ?? ranges.count
        var end = first
        var joined = range

        while end < ranges.count, ranges[end].lowerBound <= range.upperBound {
            joined = min(joined.lowerBound, ranges[end].lowerBound)..<max(joined.upperBound, ranges[end].upperBound)
            end += 1
        }

        if end > first {
            ranges[first] = joined
            ranges.removeSubrange(first + 1..<end)
            return true
        }

        guard ranges.count < capacity else {
            return false
        }

        ranges.insert(joined, at: first)

        return true
    }

    /// Moves the gap past its first `byteCount` bytes, which have come, and past the ranges that then
    /// follow without another gap. Returns how many bytes that makes together.
    mutating func advance(by byteCount: Int) -> Int {
        var reach = byteCount
        var passedCount = 0

        while passedCount < ranges.count, ranges[passedCount].lowerBound <= reach {
            reach = max(reach, ranges[passedCount].upperBound)
            passedCount += 1
        }

        ranges.removeFirst(passedCount)

        for index in ranges.indices {
            ranges[index] = ranges[index].lowerBound - reach..<ranges[index].upperBound - reach
        }

        return reach
    }

    /// Forgets every range.
    mutating func removeAll() {
        ranges.removeAll(keepingCapacity: true)
    }
}
