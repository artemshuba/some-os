import ArchAssembly
import Support

/// The translation tables the CPU walks now: the tree `boot.S` built, which every later mapping
/// grows.
///
/// - Context: Early boot or thread context, one caller at a time; see ``TranslationTables``.
enum LiveTranslation {
    /// The bits of `TTBR0_EL1` that hold the level 0 table's address, 47:12: the table is a page
    /// (Arm DDI 0487 M.d, D24.2.208; with 48-bit addresses, BADDR's bits below 12 are zero). ASID
    /// sits above them and CnP below.
    private static let tableBaseMask: UInt64 = 0x0000_ffff_ffff_f000

    /// The end of the region the kernel maps itself in: the 512 GiB that entry 0 of the level 0
    /// table covers (D8.2, Table D8-16). The rest of the lower half is left for other address
    /// spaces.
    static let kernelRegionEnd = PhysicalAddress(1 << 39)

    /// A view of the live tree, reading and writing its tables in place.
    static var tables: TranslationTables<IdentityTableMemory> {
        TranslationTables(root: root, memory: IdentityTableMemory())
    }

    /// The level 0 table `TTBR0_EL1` names.
    static var root: PhysicalAddress {
        PhysicalAddress(arch_translation_table_base() & tableBaseMask)
    }

    /// Maps the pages that cover `addresses` at their own addresses for `use`, with new tables from
    /// `source`, and makes the mapping visible before it returns. An empty range maps nothing.
    ///
    /// - Throws: ``MappingError/outsideAddressSpace`` when the pages reach above the kernel's
    ///   region; any error of ``TranslationTables/map(_:at:for:tablesFrom:)``. What was mapped
    ///   before the failure stays mapped.
    static func mapAtItself<Source: TableFrameSource & ~Copyable>(
        _ addresses: Range<PhysicalAddress>,
        for use: MemoryUse,
        tablesFrom source: inout Source
    ) throws(MappingError) {
        guard !addresses.isEmpty else {
            return
        }

        guard let pageEnd = PageGeometry.roundUp(addresses.upperBound.rawValue),
            pageEnd <= kernelRegionEnd.rawValue
        else {
            throw .outsideAddressSpace
        }

        let pages = PhysicalAddress(PageGeometry.roundDown(addresses.lowerBound.rawValue))..<PhysicalAddress(pageEnd)
        var tables = tables

        // A table write is seen by the walker only after a DSB, and by later instructions only after
        // a context synchronization event; both, whether or not the mapping was completed.
        defer { arch_synchronize_tables() }
        try tables.map(pages, at: VirtualAddress(pages.lowerBound.rawValue), for: use, tablesFrom: &source)
    }
}
