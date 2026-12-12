import Support

/// Table entries read and written in place, through the kernel's own mapping of them.
///
/// The kernel maps every table page it uses at its own address: the boot pool lies in the image's
/// data, and every later table page comes from RAM the kernel has mapped. So a table's physical
/// address is also the address the kernel reaches it at, and this is the one file that turns one
/// into a pointer for the tables.
///
/// - Context: Any context that may touch the tables; see ``TranslationTables``.
struct IdentityTableMemory: TableMemory {
    /// The size of one table entry, a 64-bit descriptor.
    private static let entryByteCount = UInt64(MemoryLayout<UInt64>.size)

    func entry(_ index: Int, ofTableAt table: PhysicalAddress) -> UInt64 {
        unsafe Self.pointer(to: index, ofTableAt: table).pointee
    }

    mutating func setEntry(_ index: Int, ofTableAt table: PhysicalAddress, to value: UInt64) {
        unsafe Self.pointer(to: index, ofTableAt: table).pointee = value
    }

    /// The address of entry `index` of the table at `table`, which must be a page the kernel maps
    /// read-write at its own address.
    private static func pointer(to index: Int, ofTableAt table: PhysicalAddress) -> UnsafeMutablePointer<UInt64> {
        precondition(index >= 0 && index < TranslationGeometry.entriesPerTable, "table index out of range")
        precondition(PageGeometry.isPageAligned(table.rawValue), "a table must start on a page")

        let address = table.rawValue + UInt64(index) * entryByteCount

        guard let pointer = unsafe UnsafeMutablePointer<UInt64>(bitPattern: UInt(address)) else {
            preconditionFailure("a table cannot lie at address zero")
        }

        return unsafe pointer
    }
}
