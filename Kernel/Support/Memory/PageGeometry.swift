/// The kernel's one page size, 4 KiB, and the arithmetic of aligning to it.
///
/// The translation granule is fixed at 4 KiB (Arm DDI 0487 M.d, D8.2.7): `boot.S` checks that the
/// CPU supports it before it turns translation on, and every table, page frame and mapping is
/// measured in these pages.
public enum PageGeometry {
    /// The number of low address bits that select a byte inside a page: 12, for 4 KiB.
    public static let pageShift = 12

    /// The size of one page, in bytes.
    public static let pageByteCount: UInt64 = 1 << UInt64(pageShift)

    /// Whether `byteCount` (an address or a size) is a whole number of pages.
    public static func isPageAligned(_ byteCount: UInt64) -> Bool {
        byteCount & (pageByteCount - 1) == 0
    }

    /// `byteCount` rounded down to the start of its page.
    public static func roundDown(_ byteCount: UInt64) -> UInt64 {
        byteCount & ~(pageByteCount - 1)
    }

    /// `byteCount` rounded up to the next page boundary, or nil when that would pass the end of the
    /// 64-bit address space; the caller treats nil as an address it cannot map.
    public static func roundUp(_ byteCount: UInt64) -> UInt64? {
        let (sum, overflow) = byteCount.addingReportingOverflow(pageByteCount - 1)
        return overflow ? nil : roundDown(sum)
    }
}
