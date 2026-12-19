import ArchAssembly
import Support

/// The check that translation runs as `boot.S` set it up: the registers it wrote, and the kernel's
/// image mapped with the protection it was linked for.
///
/// The tables are walked with ``TranslationTables/translation(of:)``, the decoder the host tests
/// pin, so a descriptor bit `boot.S` and `Support` disagree about stops every boot with a named
/// panic instead of waiting for the one fault that would show it.
///
/// - Context: Early boot, once, from ``Machine/verifyStartState()``.
enum TranslationAudit {
    // MARK: - SCTLR_EL1 (Arm DDI 0487 M.d, D24.2.174)

    /// `SCTLR_EL1.M`, bit 0: stage 1 translation is on.
    private static let translationEnabled: UInt64 = 1 << 0

    /// `SCTLR_EL1.C`, bit 2, and `I`, bit 12: data and instruction accesses may be cached.
    private static let cachesEnabled: UInt64 = 1 << 2 | 1 << 12

    /// `SCTLR_EL1.WXN`, bit 19: writable memory is never executable.
    private static let writeImpliesExecuteNever: UInt64 = 1 << 19

    // MARK: - TCR_EL1 (D24.2.193)

    /// `TCR_EL1.T0SZ`, bits 5:0, and the value `boot.S` writes: 16, a 48-bit lower half.
    private static let lowerHalfSizeMask: UInt64 = 0x3f
    private static let lowerHalfSize: UInt64 = 16

    /// `TCR_EL1.TG0`, bits 15:14, and the value `boot.S` writes: 0b00, the 4 KiB granule.
    private static let lowerHalfGranuleMask: UInt64 = 0x3 << 14
    private static let lowerHalfGranule4KiB: UInt64 = 0

    /// `TCR_EL1.EPD1`, bit 23: the upper half has no walks, so every access there faults.
    private static let upperHalfClosed: UInt64 = 1 << 23

    /// `TCR_EL1.AS`, bit 36: set for 16-bit address space identifiers. Clear, as `boot.S` leaves it,
    /// they are 8 bits, which ``AddressSpaceIdentifiers`` hands out.
    private static let wideIdentifiers: UInt64 = 1 << 36

    // MARK: - Checking

    /// Checks the registers, then the image's mappings.
    static func verify() throws(StartStateError) {
        try verifySystemControl()
        try verifyTranslationControl()

        // The kernel walks and maps its own tree through `arch_kernel_translation_table`; the CPU
        // must be walking that tree, as the kernel's, with identifier zero.
        guard arch_translation_table_base() == arch_kernel_translation_table() else {
            throw .unexpectedTableBase
        }

        guard imageIsProtectedAsLinked() else {
            throw .imageProtectionWrong
        }
    }

    /// Translation, the caches and WXN are on.
    private static func verifySystemControl() throws(StartStateError) {
        let control = arch_system_control()

        guard control & translationEnabled != 0 else {
            throw .translationOff
        }

        guard control & cachesEnabled == cachesEnabled else {
            throw .cachesOff
        }

        guard control & writeImpliesExecuteNever != 0 else {
            throw .writableMemoryCanExecute
        }
    }

    /// The lower half is 48 bits with the 4 KiB granule, the upper half is closed, and address
    /// space identifiers are 8 bits.
    private static func verifyTranslationControl() throws(StartStateError) {
        let control = arch_translation_control()

        guard control & lowerHalfSizeMask == lowerHalfSize,
            control & lowerHalfGranuleMask == lowerHalfGranule4KiB,
            control & upperHalfClosed != 0, control & wideIdentifiers == 0
        else {
            throw .unexpectedTranslationControl
        }
    }

    /// Each part of the image translates to itself as what it is on every page, the device tree's
    /// window is one 2 MiB block of constants, and every guard page is unmapped.
    private static func imageIsProtectedAsLinked() -> Bool {
        let tables = LiveTranslation.tables

        return pagesAreMapped(MemoryMap.code, as: .code, in: tables)
            && pagesAreMapped(MemoryMap.constants, as: .constants, in: tables)
            && pagesAreMapped(MemoryMap.data, as: .data, in: tables)
            && pagesAreMapped(MemoryMap.bootStack, as: .data, in: tables)
            && isMapped(MemoryMap.deviceTree.lowerBound, as: .constants, atLevel: 2, in: tables)
            && isUnmapped(MemoryMap.bootStackGuard, in: tables)
            && faultStacksAreProtected(in: tables)
    }

    /// Each core's fault stack translates to itself as data throughout, and its guard page is
    /// unmapped.
    private static func faultStacksAreProtected(in tables: borrowing TranslationTables<IdentityTableMemory>) -> Bool {
        for number in 0..<CoreIndex.limit {
            guard let core = CoreIndex(rawValue: number) else {
                return false
            }

            guard
                pagesAreMapped(MemoryMap.faultStack(of: core), as: .data, in: tables),
                isUnmapped(MemoryMap.faultStackGuard(of: core), in: tables)
            else {
                return false
            }
        }

        return true
    }

    /// Walk every page, including both sides of any internal leaf-table boundary.
    private static func pagesAreMapped(
        _ range: Range<PhysicalAddress>,
        as use: MemoryUse,
        in tables: borrowing TranslationTables<IdentityTableMemory>
    ) -> Bool {
        guard range.lowerBound < range.upperBound else {
            return false
        }

        var address = range.lowerBound

        while address < range.upperBound {
            guard isMapped(address, as: use, atLevel: TranslationGeometry.pageLevel, in: tables) else {
                return false
            }

            address = address.advanced(by: PageGeometry.pageByteCount)
        }

        return true
    }

    /// Whether `address` translates to itself for `use` through an entry at `level`.
    private static func isMapped(
        _ address: PhysicalAddress,
        as use: MemoryUse,
        atLevel level: Int,
        in tables: borrowing TranslationTables<IdentityTableMemory>
    ) -> Bool {
        tables.translation(of: VirtualAddress(address.rawValue))
            == Translation(address: address, use: use, level: level)
    }

    /// Whether neither end of `range` translates.
    private static func isUnmapped(
        _ range: Range<PhysicalAddress>,
        in tables: borrowing TranslationTables<IdentityTableMemory>
    ) -> Bool {
        tables.translation(of: VirtualAddress(range.lowerBound.rawValue)) == nil
            && tables.translation(of: VirtualAddress(range.upperBound.rawValue - 1)) == nil
    }
}
