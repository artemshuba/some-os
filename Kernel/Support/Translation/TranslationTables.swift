/// A four-level VMSAv8-64 translation tree for one address space: the 4 KiB granule, 48-bit
/// addresses, walks starting at level 0.
///
/// It owns the table memory it was given and grows by taking frames from a ``TableFrameSource``.
/// Mappings are only ever added: an entry that is valid is never changed or removed, and a block
/// is never split. That is what lets the kernel change live tables with no TLB maintenance:
/// entries that fault are never cached in a TLB, so turning an invalid entry valid needs none
/// (Arm DDI 0487 M.d, D8.16, R_XCLRD; D8.17, I_WZCBG), and the break-before-make sequence for
/// changing a valid entry never applies.
///
/// - Context: Whoever owns the address space, one caller at a time: early boot, or thread context
///   with the tree's owner holding it. Never interrupt context. Allocates nothing from the heap.
public struct TranslationTables<Memory: TableMemory & ~Copyable>: ~Copyable {
    /// The physical address of the level 0 table, the value `TTBR0_EL1` holds.
    public let root: PhysicalAddress

    /// The entries of every table of the tree.
    private var memory: Memory

    /// A tree whose root table is the page at `root`, read and written through `memory`.
    ///
    /// The root's entries are taken as they are: a new tree starts from a root of zeroes, and the
    /// kernel's own tree from the one `boot.S` built.
    public init(root: PhysicalAddress, memory: consuming Memory) {
        self.root = root
        self.memory = memory
    }

    // MARK: - Mapping

    /// Maps `addresses` at `start`, each page of the range at the matching page above `start`,
    /// using the largest blocks that fit: 1 GiB, 2 MiB, then 4 KiB.
    ///
    /// Mapping what is already mapped the same way, at any block size, succeeds and writes
    /// nothing. New tables are filled with invalid entries before they are linked, so a walker
    /// never reads an unwritten table. The caller makes the writes visible to the walker
    /// (`dsb ish`, then `isb`) before relying on the new mapping.
    ///
    /// - Throws: ``MappingError``. The part of the range below the failure stays mapped.
    public mutating func map<Source: TableFrameSource & ~Copyable>(
        _ addresses: Range<PhysicalAddress>,
        at start: VirtualAddress,
        for use: MemoryUse,
        tablesFrom source: inout Source
    ) throws(MappingError) {
        let byteCount = addresses.upperBound.rawValue - addresses.lowerBound.rawValue

        guard PageGeometry.isPageAligned(addresses.lowerBound.rawValue), PageGeometry.isPageAligned(byteCount),
            PageGeometry.isPageAligned(start.rawValue)
        else {
            throw .notPageAligned
        }

        guard TranslationGeometry.isTranslated(start.rawValue, byteCount: byteCount),
            TranslationGeometry.isTranslated(addresses.lowerBound.rawValue, byteCount: byteCount)
        else {
            throw .outsideAddressSpace
        }

        try mapRun(
            from: addresses.lowerBound, at: start, byteCount: byteCount, as: use,
            coarsestLevel: TranslationGeometry.firstBlockLevel,
            tablesFrom: &source)
    }

    // MARK: - Planning

    /// How many new tables mapping the pages of `range` would take, or nil when part of `range` is
    /// mapped already.
    ///
    /// Counted as a mapping page by page needs them: one for each table the range's pages reach
    /// that the tree lacks. A mapping with blocks needs no more. So a caller that has this many
    /// frames for tables, and changes the tree by nothing else before it maps, knows
    /// ``map(_:at:for:tablesFrom:)`` will not run out of them halfway. Reads every page's walk:
    /// bound the range first.
    ///
    /// - Precondition: `range` starts and ends on a page, below 2^48.
    public func newTableCount(toMapPagesOf range: Range<VirtualAddress>) -> Int? {
        let byteCount = range.upperBound.rawValue - range.lowerBound.rawValue

        precondition(
            PageGeometry.isPageAligned(range.lowerBound.rawValue) && PageGeometry.isPageAligned(byteCount)
                && TranslationGeometry.isTranslated(range.lowerBound.rawValue, byteCount: byteCount),
            "a range of whole pages the tree translates")

        for offset in stride(from: 0, to: byteCount, by: Int(PageGeometry.pageByteCount)) {
            if translation(of: range.lowerBound.advanced(by: offset)) != nil {
                return nil
            }
        }

        var count = 0

        for level in TranslationGeometry.rootLevel..<TranslationGeometry.pageLevel {
            let span = Self.tableByteCount(belowLevel: level)
            var address = range.lowerBound.rawValue & ~(span - 1)

            while address < range.upperBound.rawValue {
                if lacksTable(below: VirtualAddress(address), atLevel: level) {
                    count += 1
                }

                address += span
            }
        }

        return count
    }

    /// Whether the walk to `address` finds no table linked from its entry at `level`: an invalid
    /// entry on the way, or at `level` itself. A block or page on the way needs no table; mapping
    /// over it is the caller's error.
    private func lacksTable(below address: VirtualAddress, atLevel level: Int) -> Bool {
        var table = root

        for walked in TranslationGeometry.rootLevel...level {
            let raw = memory.entry(TranslationGeometry.index(of: address, atLevel: walked), ofTableAt: table)

            switch TranslationDescriptor(rawValue: raw, level: walked) {
            case .table(let next):
                table = next

            case .invalid:
                return true

            case .block, .page, .unrecognized:
                return false
            }
        }

        return false
    }

    /// The addresses one table at `level + 1` covers, which its link at `level` stands for: 512 GiB
    /// below level 0, 1 GiB below level 1, 2 MiB below level 2.
    private static func tableByteCount(belowLevel level: Int) -> UInt64 {
        (TranslationGeometry.blockByteCount(atLevel: level + 1) ?? 0) * UInt64(TranslationGeometry.entriesPerTable)
    }

    // MARK: - Walking

    /// What `address` translates to, walking the tree as the CPU would, or nil when the walk
    /// reaches an invalid entry or one this kernel does not write.
    public func translation(of address: VirtualAddress) -> Translation? {
        guard TranslationGeometry.isTranslated(address.rawValue, byteCount: 1) else {
            return nil
        }

        var table = root

        for level in TranslationGeometry.rootLevel...TranslationGeometry.pageLevel {
            let raw = memory.entry(TranslationGeometry.index(of: address, atLevel: level), ofTableAt: table)

            switch TranslationDescriptor(rawValue: raw, level: level) {
            case .table(let next):
                table = next

            case .block(let output, let use), .page(let output, let use):
                let offset = address.rawValue & ((TranslationGeometry.blockByteCount(atLevel: level) ?? 0) - 1)
                return Translation(address: output.advanced(by: offset), use: use, level: level)

            case .invalid, .unrecognized:
                return nil
            }
        }

        return nil
    }

    // MARK: - Mapping, step by step

    /// Maps `byteCount` bytes from `output` at `start`, entry by entry, each at the coarsest level
    /// from `coarsestLevel` down whose block fits the alignment and the bytes left.
    private mutating func mapRun<Source: TableFrameSource & ~Copyable>(
        from output: PhysicalAddress,
        at start: VirtualAddress,
        byteCount: UInt64,
        as use: MemoryUse,
        coarsestLevel: Int,
        tablesFrom source: inout Source
    ) throws(MappingError) {
        var mapped: UInt64 = 0

        while mapped < byteCount {
            let address = start.advanced(by: mapped)
            let physical = output.advanced(by: mapped)
            let level = Self.coarsestLevel(
                from: coarsestLevel, fitting: address.rawValue | physical.rawValue, byteCount: byteCount - mapped)
            let entrySize = TranslationGeometry.blockByteCount(atLevel: level) ?? PageGeometry.pageByteCount

            if try !place(physical, at: address, atLevel: level, as: use, tablesFrom: &source) {
                // A table already covers this block's span with finer mappings: map the span at the
                // next level instead, so a block is never written over a table.
                try mapRun(
                    from: physical, at: address, byteCount: entrySize, as: use, coarsestLevel: level + 1,
                    tablesFrom: &source)
            }

            mapped += entrySize
        }
    }

    /// Writes one block or page entry for `address` at `level`, making the tables on the way.
    ///
    /// - Returns: true when the entry is written or already says the same; false when the entry's
    ///   place holds a table link, so the caller maps the span at a finer level.
    private mutating func place<Source: TableFrameSource & ~Copyable>(
        _ output: PhysicalAddress,
        at address: VirtualAddress,
        atLevel level: Int,
        as use: MemoryUse,
        tablesFrom source: inout Source
    ) throws(MappingError) -> Bool {
        var table = root

        for walked in TranslationGeometry.rootLevel..<level {
            let index = TranslationGeometry.index(of: address, atLevel: walked)

            switch TranslationDescriptor(rawValue: memory.entry(index, ofTableAt: table), level: walked) {
            case .table(let next):
                table = next

            case .invalid:
                table = try linkNewTable(at: index, ofTableAt: table, level: walked, tablesFrom: &source)

            case .block(let blockOutput, let blockUse):
                // A coarser block covers the address already: accept it only if it maps this span
                // to the same place in the same way.
                let offset = address.rawValue & ((TranslationGeometry.blockByteCount(atLevel: walked) ?? 0) - 1)

                guard blockUse == use, blockOutput.advanced(by: offset) == output else {
                    throw .alreadyMapped(address)
                }

                return true

            case .page, .unrecognized:
                throw .alreadyMapped(address)
            }
        }

        let index = TranslationGeometry.index(of: address, atLevel: level)
        let wanted: TranslationDescriptor =
            level == TranslationGeometry.pageLevel ? .page(output, use) : .block(output, use)
        let existing = TranslationDescriptor(rawValue: memory.entry(index, ofTableAt: table), level: level)

        switch existing {
        case .invalid:
            memory.setEntry(index, ofTableAt: table, to: wanted.rawValue(level: level))
            return true

        case .table:
            return false

        case .block, .page, .unrecognized:
            guard existing == wanted else {
                throw .alreadyMapped(address)
            }

            return true
        }
    }

    /// Takes a frame, fills it with invalid entries, and links it from entry `index` of `table`.
    ///
    /// - Returns: The new table's address.
    private mutating func linkNewTable<Source: TableFrameSource & ~Copyable>(
        at index: Int,
        ofTableAt table: PhysicalAddress,
        level: Int,
        tablesFrom source: inout Source
    ) throws(MappingError) -> PhysicalAddress {
        guard let frame = source.takeTableFrame() else {
            throw .outOfTableFrames
        }

        for entry in 0..<TranslationGeometry.entriesPerTable {
            memory.setEntry(entry, ofTableAt: frame, to: TranslationDescriptor.invalid.rawValue(level: level + 1))
        }

        memory.setEntry(index, ofTableAt: table, to: TranslationDescriptor.table(frame).rawValue(level: level))
        return frame
    }

    // MARK: - Address arithmetic

    /// The coarsest level from `firstLevel` to 3 whose block size divides `alignedBits` and is no
    /// larger than `byteCount`. Level 3 always qualifies, since the caller checked page alignment.
    private static func coarsestLevel(from firstLevel: Int, fitting alignedBits: UInt64, byteCount: UInt64) -> Int {
        for level in firstLevel..<TranslationGeometry.pageLevel {
            if let size = TranslationGeometry.blockByteCount(atLevel: level), alignedBits % size == 0, byteCount >= size
            {
                return level
            }
        }

        return TranslationGeometry.pageLevel
    }
}
