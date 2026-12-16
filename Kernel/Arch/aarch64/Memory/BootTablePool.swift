import Support
import Synchronization

/// The table pages the boot translation tables come from before there is a frame allocator: the
/// pool `Boot/kernel.ld` reserves inside the image's data.
///
/// `boot.S` fills the pool's first pages for the image's own tables and publishes how many. This
/// hands out the rest, each page once, in order; a page is never returned. The pages are zero, and
/// so invalid entries, because `boot.S` clears the pool with `.bss`.
///
/// - Context: Any; taking a page is one atomic add.
struct BootTablePool: TableFrameSource {
    /// How many pages after the boot stub's have been handed out. Counts on past the pool's end
    /// once it is exhausted, which is harmless: every later request fails.
    private static let pagesTaken = Atomic<Int>(0)

    #if EFI_TEST
        /// Measured after adoption. A failed allocation already stopped the boot.
        static var used: Int { MemoryMap.bootTablesUsedByStub + pagesTaken.load(ordering: .relaxed) }
    #endif

    mutating func takeTableFrame() -> PhysicalAddress? {
        let pool = MemoryMap.bootTables
        let poolPageCount = Int((pool.upperBound.rawValue - pool.lowerBound.rawValue) >> PageGeometry.pageShift)
        let index = MemoryMap.bootTablesUsedByStub + Self.pagesTaken.wrappingAdd(1, ordering: .relaxed).oldValue

        guard index < poolPageCount else {
            return nil
        }

        return pool.lowerBound.advanced(by: UInt64(index) << PageGeometry.pageShift)
    }
}
