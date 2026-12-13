/// One 64-bit entry of a VMSAv8-64 translation table with the 4 KiB granule, decoded.
///
/// The kernel writes four shapes of entry: nothing, a link to the next table, a block, and a page.
/// A block or page carries a ``MemoryUse``, which decides every attribute bit. Decoding is exact:
/// a valid entry with any bit set that the kernel would not have written is ``unrecognized(_:)``,
/// so the start-state audit catches a disagreement between `boot.S` and this type.
///
/// The bit layout is Arm DDI 0487 M.d, D8.3: the descriptor type is bits `[1:0]` (Table D8-48), the
/// output address is bits `[47:12]` of a table or page entry and the block's own bits of a block
/// entry (D8.3.1), and the attributes are those of Table D8-52.
public enum TranslationDescriptor: Equatable {
    /// An entry with bit 0 clear: every access through it is a translation fault (R_KHVQT).
    case invalid

    /// A link to the table page for the next level.
    case table(PhysicalAddress)

    /// A block: 1 GiB at level 1, 2 MiB at level 2, starting at the address.
    case block(PhysicalAddress, MemoryUse)

    /// A 4 KiB page at level 3, starting at the address.
    case page(PhysicalAddress, MemoryUse)

    /// A valid entry this kernel never writes. Its raw value is kept for the panic that reports it.
    case unrecognized(UInt64)

    // MARK: - Encoding

    /// Bit 0, set in every valid entry (R_KHVQT).
    private static let validBit: UInt64 = 1 << 0

    /// Bit 1: set for a table link at levels 0 to 2 and for a page at level 3, clear for a block
    /// (Table D8-48).
    private static let tableOrPageBit: UInt64 = 1 << 1

    /// Bits `[47:12]`: the output address of a table link or a page (D8.3.1).
    private static let pageAddressMask: UInt64 = 0x0000_FFFF_FFFF_F000

    /// `AttrIndx`, bits `[4:2]`, set to 1: entry 1 of `MAIR_EL1`, Device-nGnRE. Entry 0, Normal
    /// Write-Back memory, is an index of zero (D8.6.1, R_HHGNL). `boot.S` programs `MAIR_EL1` to
    /// match.
    private static let deviceAttributeIndex: UInt64 = 1 << 2

    /// `AP[2]`, bit 7: read-only at EL1; clear is read-write (D8.4.1.2.1, Table D8-63).
    private static let readOnly: UInt64 = 1 << 7

    /// `AP[1]`, bit 6: EL0 has the same data access as EL1; clear is none (Table D8-63).
    private static let unprivilegedAccess: UInt64 = 1 << 6

    /// `SH`, bits `[9:8]`, set to `0b11`: Inner Shareable (D8.6.2, Table D8-95). Device memory
    /// leaves them zero, because its shareability is fixed by the memory type.
    private static let innerShareable: UInt64 = 0b11 << 8

    /// `nG`, bit 11: not global. The TLB keeps the entry for the address space identifier in
    /// `TTBR0_EL1` only (D8.3.1, Table D8-52; the identifier sits in `TTBR0_EL1[63:48]`, D24.2.208).
    private static let notGlobal: UInt64 = 1 << 11

    /// `AF`, bit 10: the Access flag. Clear would fault on first use, since the kernel enables no
    /// hardware management of the flag (D8.5.1, R_SWTYY).
    private static let accessFlag: UInt64 = 1 << 10

    /// `PXN`, bit 53: never executable at EL1 (D8.4.1.2.3, R_LWPVL).
    private static let privilegedExecuteNever: UInt64 = 1 << 53

    /// `UXN`, bit 54: never executable at EL0 (D8.4.1.2.3, R_RBDFT). Set everywhere: the kernel's
    /// mappings are never code for EL0.
    private static let unprivilegedExecuteNever: UInt64 = 1 << 54

    /// The bits that are neither the type nor the output address of a block or page.
    private static let attributeMask: UInt64 = ~(pageAddressMask | validBit | tableOrPageBit)

    // MARK: - Decoding

    /// Decodes the raw entry `rawValue` found at table level `level`, 0 to 3.
    public init(rawValue: UInt64, level: Int) {
        precondition(
            level >= TranslationGeometry.rootLevel && level <= TranslationGeometry.pageLevel, "a table level is 0 to 3")

        guard rawValue & Self.validBit != 0 else {
            self = .invalid
            return
        }

        let isTableOrPage = rawValue & Self.tableOrPageBit != 0

        if level < TranslationGeometry.pageLevel, isTableOrPage {
            self = Self.decodeTable(rawValue)
        } else if level == TranslationGeometry.pageLevel, isTableOrPage {
            self =
                Self.decodeOutput(rawValue, alignment: PageGeometry.pageByteCount).map { .page($0, $1) }
                ?? .unrecognized(rawValue)
        } else if let blockSize = TranslationGeometry.blockByteCount(atLevel: level),
            level < TranslationGeometry.pageLevel
        {
            self = Self.decodeOutput(rawValue, alignment: blockSize).map { .block($0, $1) } ?? .unrecognized(rawValue)
        } else {
            // A block at level 0 needs 52-bit addresses (Table D8-17), and bit 1 clear at level 3 is
            // reserved (Table D8-48): neither is an entry the kernel writes.
            self = .unrecognized(rawValue)
        }
    }

    /// The raw entry for this descriptor at table level `level`.
    ///
    /// - Important: Traps for a shape the level cannot hold: a table link at level 3, a block at level
    ///   0 or 3, a page anywhere but level 3, an address not aligned to the entry's size, or
    ///   ``invalid``'s and ``unrecognized(_:)``'s opposites. Those are kernel bugs, not input.
    public func rawValue(level: Int) -> UInt64 {
        switch self {
        case .invalid:
            return 0

        case .table(let address):
            precondition(level < TranslationGeometry.pageLevel, "a table link exists at levels 0 to 2 only")
            precondition(address.rawValue & ~Self.pageAddressMask == 0, "a table is a page-aligned 48-bit address")
            return address.rawValue | Self.tableOrPageBit | Self.validBit

        case .block(let address, let use):
            let blockSize = TranslationGeometry.blockByteCount(atLevel: level)
            precondition(
                blockSize != nil && level != TranslationGeometry.pageLevel, "a block exists at levels 1 and 2 only")
            precondition(address.rawValue % (blockSize ?? 1) == 0, "a block starts on its own size")
            precondition(address.rawValue & ~Self.pageAddressMask == 0, "a block lies below 2^48")
            return address.rawValue | Self.attributes(for: use) | Self.validBit

        case .page(let address, let use):
            precondition(level == TranslationGeometry.pageLevel, "a page exists at level 3 only")
            precondition(address.rawValue & ~Self.pageAddressMask == 0, "a page is a page-aligned 48-bit address")
            return address.rawValue | Self.attributes(for: use) | Self.tableOrPageBit | Self.validBit

        case .unrecognized(let rawValue):
            return rawValue
        }
    }

    // MARK: - Attributes

    /// The attribute bits of a block or page used as `use` (Table D8-52).
    private static func attributes(for use: MemoryUse) -> UInt64 {
        let neverExecuted = privilegedExecuteNever | unprivilegedExecuteNever

        switch use {
        case .code: return accessFlag | innerShareable | readOnly | unprivilegedExecuteNever
        case .constants: return accessFlag | innerShareable | readOnly | neverExecuted
        case .data: return accessFlag | innerShareable | neverExecuted
        case .device: return accessFlag | deviceAttributeIndex | neverExecuted
        case .boxCode:
            return accessFlag | innerShareable | readOnly | unprivilegedAccess | notGlobal | privilegedExecuteNever
        case .boxConstants:
            return accessFlag | innerShareable | readOnly | unprivilegedAccess | notGlobal | neverExecuted
        case .boxData: return accessFlag | innerShareable | unprivilegedAccess | notGlobal | neverExecuted
        }
    }

    /// The use whose attribute bits are exactly `attributes`, or nil when no use has them.
    ///
    /// The cases are tried one by one rather than from an array, which would allocate.
    private static func use(forAttributes attributes: UInt64) -> MemoryUse? {
        if attributes == Self.attributes(for: .code) {
            return .code
        } else if attributes == Self.attributes(for: .constants) {
            return .constants
        } else if attributes == Self.attributes(for: .data) {
            return .data
        } else if attributes == Self.attributes(for: .device) {
            return .device
        } else if attributes == Self.attributes(for: .boxCode) {
            return .boxCode
        } else if attributes == Self.attributes(for: .boxConstants) {
            return .boxConstants
        } else if attributes == Self.attributes(for: .boxData) {
            return .boxData
        } else {
            return nil
        }
    }

    /// A table link, when nothing but the address and the type is set. The table attributes in bits
    /// `[63:59]` (D8.3.1.1) are ones the kernel never writes.
    private static func decodeTable(_ rawValue: UInt64) -> TranslationDescriptor {
        guard rawValue & attributeMask == 0 else {
            return .unrecognized(rawValue)
        }

        return .table(PhysicalAddress(rawValue & pageAddressMask))
    }

    /// The address and use of a block or page whose output is aligned to `alignment` bytes, or nil
    /// when its address has bits below that alignment or its attributes match no use.
    private static func decodeOutput(_ rawValue: UInt64, alignment: UInt64) -> (PhysicalAddress, MemoryUse)? {
        let address = rawValue & pageAddressMask

        guard address % alignment == 0, let use = use(forAttributes: rawValue & attributeMask) else {
            return nil
        }

        return (PhysicalAddress(address), use)
    }
}
