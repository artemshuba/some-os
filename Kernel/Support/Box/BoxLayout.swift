/// Where a box's program, heap and stack lie in its address space.
///
/// A box has the second 512 GiB of the lower half: entry 1 of its level 0 table, where entry 0 is
/// the kernel's (owner, 2026-12-13). Its addresses keep bit 63 clear, which an Embedded Swift program
/// in a box will need, since Embedded Swift 6.4.3 treats an object above it as immortal.
public enum BoxLayout {
    /// The box's region, `[512 GiB, 1 TiB)`: what entry 1 of a level 0 table covers with the 4 KiB
    /// granule (Arm DDI 0487 M.d, D8.2, Table D8-16).
    public static let region = VirtualAddress(1 << 39)..<VirtualAddress(1 << 40)

    /// Where a program is loaded, and where it is linked: the start of the region.
    public static let programBase = region.lowerBound

    /// How many pages the stack has: 64 KiB.
    public static let stackPageCount = 16

    /// The stack, at the top of the region; it grows down. Nothing is ever mapped right below it
    /// (``stackGuardPageCount``), so an overflow faults.
    public static let stack =
        VirtualAddress(
            region.upperBound.rawValue - UInt64(stackPageCount) * PageGeometry.pageByteCount)..<region.upperBound

    /// How many pages below the stack stay unmapped, its guard: 64 KiB, so a frame up to that size
    /// cannot jump it.
    public static let stackGuardPageCount = 16
}
