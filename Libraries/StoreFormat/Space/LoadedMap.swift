/// An allocation map in memory, with what was taken and freed in it since it was last published.
struct LoadedMap: Sendable {
    /// The map. A zone's has the bits as they are now; the entries of one above are the published ones.
    var map: AllocationMap

    /// How many blocks are free under each map below, counting what changed since. Empty for a zone's.
    var childFreeBlockCounts: [Int] = []

    /// How many blocks are free under it, counting what changed since.
    var freeBlockCount: Int

    /// What the current publication says of it.
    var current: MapEntry

    /// What the one before that says of it.
    var previous: MapEntry

    /// Whether something was taken or freed in it since.
    var isChanged = false

    /// The slot that neither publication uses, for the next version.
    var unusedSlot: Int {
        var slot = 0

        while slot == current.slot || slot == previous.slot {
            slot += 1
        }

        return slot
    }
}
