import _Concurrency

/// Holding the maps against what a scrub found.
extension BlockMap {
    /// How many blocks the map of the zone of `marks` says are free though something was found there.
    ///
    /// - Throws: What reading a map throws.
    mutating func freeBlockCount<Medium: StoreMedium & ~Copyable>(
        among marks: MarkPage,
        on medium: borrowing Medium
    ) async throws(StoreFailure) -> Int {
        forgetUnchangedMaps()
        let map = try await map(MapPlace(level: 0, index: marks.zone), on: medium).map
        var count = 0

        for word in marks.occupied.indices where marks.occupied[word] != 0 {
            for bit in 0..<MarkPage.wordBitCount where marks.occupied[word] & 1 << bit != 0 {
                count += map.isOccupied(word * MarkPage.wordBitCount + bit) ? 0 : 1
            }
        }

        return count
    }
}
