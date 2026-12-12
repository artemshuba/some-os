/// What a virtual address translates to: the physical address, the kind of memory, and the level
/// of the table walk that found it.
public struct Translation: Equatable {
    /// The physical address the virtual address reaches.
    public let address: PhysicalAddress

    /// What the memory is mapped as.
    public let use: MemoryUse

    /// The table level whose entry ended the walk: 1 for a 1 GiB block, 2 for a 2 MiB block, 3 for
    /// a 4 KiB page.
    public let level: Int

    /// Makes a translation.
    public init(address: PhysicalAddress, use: MemoryUse, level: Int) {
        self.address = address
        self.use = use
        self.level = level
    }
}
