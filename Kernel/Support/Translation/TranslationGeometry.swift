/// The shape of a VMSAv8-64 translation tree with the 4 KiB granule and 48-bit addresses: its
/// levels, the size each level's entry covers, and which address bits index each level.
///
/// Arm DDI 0487 M.d, D8.2: with `TCR_EL1.T0SZ` = 16 the walk starts at level 0 (Table D8-18), each
/// level's index is 9 bits of the address (Table D8-16), and blocks exist at levels 1 and 2 only
/// (Table D8-17).
public enum TranslationGeometry {
    /// The number of 64-bit entries in one table page: 4 KiB / 8 bytes.
    public static let entriesPerTable = 512

    /// The number of address bits the tree translates: 48, so `TCR_EL1.T0SZ` is 64 - 48 = 16.
    public static let addressBits = 48

    /// The first level of a walk, whose table is the root that `TTBR0_EL1` names.
    public static let rootLevel = 0

    /// The first level that holds blocks: 1 GiB blocks at level 1.
    public static let firstBlockLevel = 1

    /// The last level of a walk, whose entries are 4 KiB pages.
    public static let pageLevel = 3

    /// The number of bits of a virtual address each level's index takes.
    private static let indexBits = 9

    /// The size in bytes one entry at `level` covers: 1 GiB at level 1, 2 MiB at level 2, 4 KiB at
    /// level 3, and nil at level 0, which holds only table links.
    public static func blockByteCount(atLevel level: Int) -> UInt64? {
        guard level >= firstBlockLevel, level <= pageLevel else {
            return nil
        }

        return PageGeometry.pageByteCount << UInt64(indexBits * (pageLevel - level))
    }

    /// The index of `address`'s entry in its table at `level`: bits `[47:39]` at level 0, `[38:30]`
    /// at level 1, `[29:21]` at level 2, `[20:12]` at level 3.
    public static func index(of address: VirtualAddress, atLevel level: Int) -> Int {
        let shift = UInt64(PageGeometry.pageShift + indexBits * (pageLevel - level))
        return Int((address.rawValue >> shift) & UInt64(entriesPerTable - 1))
    }

    /// Whether `byteCount` bytes from `address` lie below 2^48, the end of what a tree translates.
    public static func isTranslated(_ address: UInt64, byteCount: UInt64) -> Bool {
        let limit: UInt64 = 1 << UInt64(addressBits)
        return address < limit && byteCount <= limit - address
    }
}
