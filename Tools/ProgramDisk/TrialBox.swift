import Support

/// A box's page frames and translation tables without the memory behind them: what tells whether a box of the
/// kernel's can load a program.
///
/// It takes the frames in the kernel's order and through the kernel's own types, so that the two agree on what
/// fits: a box's root table, then each segment and the stack, with the tables that map them.
enum TrialBox {
    /// The entries of translation tables by where they would lie. What was not written is zero, an invalid entry.
    private struct Tables: TableMemory {
        private var entries: [UInt64: UInt64] = [:]

        func entry(_ index: Int, ofTableAt table: PhysicalAddress) -> UInt64 {
            entries[Self.place(of: index, in: table)] ?? 0
        }

        mutating func setEntry(_ index: Int, ofTableAt table: PhysicalAddress, to value: UInt64) {
            entries[Self.place(of: index, in: table)] = value
        }

        private static func place(of index: Int, in table: PhysicalAddress) -> UInt64 {
            table.rawValue + UInt64(index * MemoryLayout<UInt64>.size)
        }
    }

    /// Whether a box has the page frames to load `program` and give it a stack.
    static func canLoad(_ program: ELFImage) -> Bool {
        let byteCount = UInt64(BoxFrameBudget.pageCountPerBox) * PageGeometry.pageByteCount
        var budget = BoxFrameBudget(frames: PhysicalAddress(0)..<PhysicalAddress(byteCount))

        guard let root = budget.takeTableFrame() else {
            return false
        }

        var tables = TranslationTables(root: root, memory: Tables())

        for segment in program.segments {
            guard load(segment.pageCount, at: segment.addresses.lowerBound, for: segment.use, &tables, &budget) else {
                return false
            }
        }

        return load(BoxLayout.stackPageCount, at: BoxLayout.stack.lowerBound, for: .boxData, &tables, &budget)
    }

    /// Takes `pageCount` frames of `budget` and maps them at `address`; returns whether there were enough, for the
    /// new tables too.
    private static func load(
        _ pageCount: Int,
        at address: VirtualAddress,
        for use: MemoryUse,
        _ tables: inout TranslationTables<Tables>,
        _ budget: inout BoxFrameBudget
    ) -> Bool {
        guard let frames = budget.take(pageCount: pageCount) else {
            return false
        }

        do {
            try tables.map(frames, at: address, for: use, tablesFrom: &budget)
            return true
        } catch {
            return false
        }
    }
}
