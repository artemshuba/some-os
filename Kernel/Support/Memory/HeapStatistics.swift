/// How much memory a ``Heap`` has, and how much of it is in use.
public struct HeapStatistics: Equatable, Sendable {
    /// How many regions the heap has been given.
    public let regionCount: Int

    /// The bytes of all regions together, their headers included.
    public let byteCount: Int

    /// The bytes of the blocks given out and not yet taken back, their headers included.
    public let bytesInUse: Int

    public init(regionCount: Int, byteCount: Int, bytesInUse: Int) {
        self.regionCount = regionCount
        self.byteCount = byteCount
        self.bytesInUse = bytesInUse
    }
}
