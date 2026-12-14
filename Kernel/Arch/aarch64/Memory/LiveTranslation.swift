import ArchAssembly
import Support

/// The translation tables the CPU walks now: the tree `boot.S` built, which every later mapping
/// grows.
///
/// - Context: Early boot or thread context, one caller at a time; see ``TranslationTables``.
enum LiveTranslation {
    /// The value of `TTBR0_EL1` that names the kernel's own tree, as `boot.S` set it: the kernel's
    /// level 0 table and address space identifier zero. A box's thread switches back to it after
    /// each run of its box, and again before the box's tables go.
    static var kernelTableBase: UInt64 {
        arch_kernel_translation_table()
    }

    /// A view of the live tree, reading and writing its tables in place.
    static var tables: TranslationTables<IdentityTableMemory> {
        TranslationTables(root: root, memory: IdentityTableMemory())
    }

    /// The end of the part of the kernel's region that is mapped at its own addresses: the start of
    /// the thread-stack region. RAM and device registers must lie below it.
    static var identityRegionEnd: PhysicalAddress {
        PhysicalAddress(MemoryMap.threadStacks.lowerBound.rawValue)
    }

    /// The kernel's level 0 table. Entry 0 of every box's level 0 table is a copy of its entry 0.
    static var root: PhysicalAddress {
        PhysicalAddress(arch_kernel_translation_table())
    }

    /// Maps the pages that cover `addresses` at their own addresses for `use`, with new tables from
    /// `source`, and makes the mapping visible before it returns. An empty range maps nothing.
    ///
    /// - Throws: ``MappingError/outsideAddressSpace`` when the pages reach the thread-stack region or
    ///   above; any error of ``TranslationTables/map(_:at:for:tablesFrom:)``. What was mapped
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
            pageEnd <= identityRegionEnd.rawValue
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

    /// Maps the page frames of `frames` at `address` and up for `use`, with new tables from
    /// `source`, and makes the mapping visible before it returns.
    ///
    /// - Throws: any error of ``TranslationTables/map(_:at:for:tablesFrom:)``. What was mapped before
    ///   the failure stays mapped.
    static func map<Source: TableFrameSource & ~Copyable>(
        _ frames: Range<PhysicalAddress>,
        at address: VirtualAddress,
        for use: MemoryUse,
        tablesFrom source: inout Source
    ) throws(MappingError) {
        var tables = tables

        // Visible to the walker and to later instructions, as in `mapAtItself`.
        defer { arch_synchronize_tables() }
        try tables.map(frames, at: address, for: use, tablesFrom: &source)
    }
}
