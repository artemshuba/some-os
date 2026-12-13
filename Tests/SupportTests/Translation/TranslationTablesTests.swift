import Support
import Testing

/// Mapping with the largest blocks that fit, walking the tree back, and the rules that let the
/// kernel change live tables without TLB maintenance: nothing valid is ever replaced, and a new
/// table is filled before it is linked.
struct TranslationTablesTests {
    /// The root table of every tree here; its entries start as zero.
    private static let root = PhysicalAddress(0x6000_0000)

    private static let kibibytes4: UInt64 = 0x1000
    private static let mebibytes2: UInt64 = 0x20_0000
    private static let gibibyte: UInt64 = 0x4000_0000

    @Test func aSinglePageMapsAtLevelThreeThroughThreeNewTables() throws {
        var tree = Tree()

        try Self.identityMap(0x4020_0000, Self.kibibytes4, .code, into: &tree)

        #expect(
            tree.tables.translation(of: VirtualAddress(0x4020_0123))
                == Translation(address: PhysicalAddress(0x4020_0123), use: .code, level: 3))
        #expect(tree.source.given.count == 3, "levels 1, 2 and 3 are new tables under the root")
        #expect(tree.tables.translation(of: VirtualAddress(0x4020_1000)) == nil, "the next page is unmapped")
    }

    @Test func anAlignedTwoMebibyteRunIsOneLevelTwoBlock() throws {
        var tree = Tree()

        try Self.identityMap(0x4000_0000, Self.mebibytes2, .constants, into: &tree)

        #expect(tree.tables.translation(of: VirtualAddress(0x401F_FFFF))?.level == 2)
        #expect(tree.source.given.count == 2, "no level 3 table is needed")
    }

    @Test func anAlignedGibibyteIsOneLevelOneBlock() throws {
        var tree = Tree()

        try Self.identityMap(0x4000_0000, Self.gibibyte, .data, into: &tree)

        #expect(tree.tables.translation(of: VirtualAddress(0x7FFF_F000))?.level == 1)
        #expect(tree.source.given.count == 1, "only the level 1 table under the root")
    }

    @Test func aRunWithUnalignedEndsUsesPagesAroundBlocks() throws {
        var tree = Tree()
        let start: UInt64 = 0x401F_F000

        try Self.identityMap(start, 2 * Self.kibibytes4 + Self.mebibytes2, .data, into: &tree)

        #expect(tree.tables.translation(of: VirtualAddress(start))?.level == 3, "the page before the block")
        #expect(tree.tables.translation(of: VirtualAddress(0x4000_0000 + Self.mebibytes2))?.level == 2, "the block")
        #expect(tree.tables.translation(of: VirtualAddress(0x4040_0000))?.level == 3, "the page after it")
        #expect(tree.tables.translation(of: VirtualAddress(0x4040_1000)) == nil, "nothing past the run")
    }

    @Test func aNonIdentityMappingTranslatesToItsOutput() throws {
        var tree = Tree()
        let output = PhysicalAddress(0x4800_0000)

        try tree.tables.map(
            output..<output.advanced(by: Self.kibibytes4), at: VirtualAddress(0x80_0000_0000), for: .data,
            tablesFrom: &tree.source)

        #expect(tree.tables.translation(of: VirtualAddress(0x80_0000_0010))?.address == PhysicalAddress(0x4800_0010))
    }

    @Test func mappingTheSameRangeAgainWritesNothing() throws {
        var tree = Tree()
        try Self.identityMap(0x4020_0000, 3 * Self.kibibytes4, .data, into: &tree)
        let writesBefore = tree.storage.writes.count

        try Self.identityMap(0x4020_0000, 3 * Self.kibibytes4, .data, into: &tree)

        #expect(tree.storage.writes.count == writesBefore, "an identical mapping is left alone")
    }

    @Test func aPageInsideAnIdenticalBlockIsAlreadyMapped() throws {
        var tree = Tree()
        try Self.identityMap(0x4000_0000, Self.mebibytes2, .data, into: &tree)
        let writesBefore = tree.storage.writes.count

        try Self.identityMap(0x4010_0000, Self.kibibytes4, .data, into: &tree)

        #expect(tree.storage.writes.count == writesBefore, "the block already maps the page the same way")
    }

    @Test func aBlockOverIdenticalPagesMapsTheRestAsPages() throws {
        var tree = Tree()
        try Self.identityMap(0x4000_0000, Self.kibibytes4, .data, into: &tree)

        try Self.identityMap(0x4000_0000, Self.mebibytes2, .data, into: &tree)

        #expect(tree.tables.translation(of: VirtualAddress(0x401F_F000))?.level == 3, "the table is not overwritten")
    }

    @Test func aDifferentUseOverAnExistingMappingIsRefused() throws {
        var tree = Tree()
        try Self.identityMap(0x4020_0000, Self.kibibytes4, .code, into: &tree)

        #expect(throws: MappingError.alreadyMapped(VirtualAddress(0x4020_0000))) {
            try Self.identityMap(0x4020_0000, Self.kibibytes4, .data, into: &tree)
        }
    }

    @Test func aDifferentOutputOverAnExistingBlockIsRefused() throws {
        var tree = Tree()
        try Self.identityMap(0x4000_0000, Self.mebibytes2, .data, into: &tree)
        let elsewhere = PhysicalAddress(0x5000_0000)

        #expect(throws: MappingError.alreadyMapped(VirtualAddress(0x4000_1000))) {
            try tree.tables.map(
                elsewhere..<elsewhere.advanced(by: Self.kibibytes4), at: VirtualAddress(0x4000_1000), for: .data,
                tablesFrom: &tree.source)
        }
    }

    @Test func aRangeOffPageBoundariesIsRefused() {
        var tree = Tree()

        #expect(throws: MappingError.notPageAligned) {
            try Self.identityMap(0x4020_0800, Self.kibibytes4, .data, into: &tree)
        }
        #expect(throws: MappingError.notPageAligned) {
            try Self.identityMap(0x4020_0000, 0x800, .data, into: &tree)
        }
    }

    @Test func aRangeReachingPastTwoToTheFortyEighthIsRefused() {
        var tree = Tree()

        #expect(throws: MappingError.outsideAddressSpace) {
            try Self.identityMap((1 << 48) - Self.kibibytes4, 2 * Self.kibibytes4, .data, into: &tree)
        }
    }

    @Test func runningOutOfTableFramesIsAnError() {
        var tree = Tree(frameCount: 2)

        #expect(throws: MappingError.outOfTableFrames) {
            try Self.identityMap(0x4020_0000, Self.kibibytes4, .data, into: &tree)
        }
    }

    @Test func aNewTableIsFilledWithInvalidEntriesBeforeItIsLinked() throws {
        var tree = Tree()

        try Self.identityMap(0x4020_0000, Self.kibibytes4, .data, into: &tree)

        for frame in tree.source.given {
            let fills = tree.storage.writes.indices.filter {
                tree.storage.writes[$0].table == frame && tree.storage.writes[$0].value == 0
            }
            let link = tree.storage.writes.firstIndex { $0.value & ~0xFFF == frame.rawValue && $0.value & 0b11 == 0b11 }
            #expect(fills.count == TranslationGeometry.entriesPerTable, "every entry of \(frame) is cleared")
            #expect((fills.last ?? .max) < (link ?? -1), "\(frame) is cleared before it is linked")
        }
    }

    @Test func anAddressPastTheTranslatedRangeHasNoTranslation() {
        let tree = Tree()

        #expect(tree.tables.translation(of: VirtualAddress(1 << 48)) == nil)
        #expect(tree.tables.translation(of: VirtualAddress(0)) == nil, "an empty tree maps nothing")
    }

    @Test func aWalkThroughAnUnrecognizedEntryFindsNothing() throws {
        var tree = Tree()
        try Self.identityMap(0x4020_0000, Self.kibibytes4, .data, into: &tree)
        let levelThree = tree.source.given[2]
        tree.storage.entries[levelThree.rawValue] = 0x0040_0000_4020_0703

        #expect(tree.tables.translation(of: VirtualAddress(0x4020_0000)) == nil, "a writable executable page")
    }

    // MARK: - Planning

    @Test func aPageInAnEmptyTreeNeedsThreeTables() {
        let tree = Tree()

        #expect(tree.tables.newTableCount(toMapPagesOf: Self.pages(0x4020_0000, count: 1)) == 3)
    }

    @Test func thePageNextToAMappedOneNeedsNoTable() throws {
        var tree = Tree()
        try Self.identityMap(0x4020_0000, Self.kibibytes4, .data, into: &tree)

        #expect(tree.tables.newTableCount(toMapPagesOf: Self.pages(0x4020_1000, count: 4)) == 0)
    }

    @Test func pagesPastATwoMebibyteLineNeedATableOfTheirOwn() throws {
        var tree = Tree()
        try Self.identityMap(0x401F_F000, Self.kibibytes4, .data, into: &tree)
        let countBefore = tree.source.given.count

        let planned = tree.tables.newTableCount(toMapPagesOf: Self.pages(0x4020_0000, count: 2))
        try Self.identityMap(0x4020_0000, 2 * Self.kibibytes4, .data, into: &tree)

        #expect(planned == 1, "one level 3 table for the next 2 MiB")
        #expect(tree.source.given.count - countBefore == planned, "the mapping took as many as planned")
    }

    @Test func aRangeAcrossAGibibyteLineInAnEmptyTreeCountsEveryLevel() {
        let tree = Tree()

        // Level 1 once; levels 2 and 3 on each side of the line.
        #expect(tree.tables.newTableCount(toMapPagesOf: Self.pages(0x7FFF_F000, count: 2)) == 5)
    }

    @Test func aRangeWithAMappedPageIsRefused() throws {
        var tree = Tree()
        try Self.identityMap(0x4020_3000, Self.kibibytes4, .data, into: &tree)

        #expect(tree.tables.newTableCount(toMapPagesOf: Self.pages(0x4020_0000, count: 8)) == nil)
    }

    @Test func aRangeInsideABlockIsRefused() throws {
        var tree = Tree()
        try Self.identityMap(0x4000_0000, Self.mebibytes2, .data, into: &tree)

        #expect(tree.tables.newTableCount(toMapPagesOf: Self.pages(0x4010_0000, count: 1)) == nil)
    }

    // MARK: - Helpers

    /// The addresses of `count` pages from `start`.
    private static func pages(_ start: UInt64, count: UInt64) -> Range<VirtualAddress> {
        VirtualAddress(start)..<VirtualAddress(start + count * kibibytes4)
    }

    /// A tree with an empty root, the storage behind it, and a source of frames for new tables.
    private struct Tree: ~Copyable {
        var tables: TranslationTables<DictionaryTableMemory>
        let storage: DictionaryTableMemory.Storage
        var source: CountedFrameSource

        init(frameCount: Int = 16) {
            let memory = DictionaryTableMemory()
            storage = memory.storage
            tables = TranslationTables(root: TranslationTablesTests.root, memory: memory)
            source = CountedFrameSource(count: frameCount)
        }
    }

    /// Maps `byteCount` bytes from `start` at themselves.
    private static func identityMap(
        _ start: UInt64,
        _ byteCount: UInt64,
        _ use: MemoryUse,
        into tree: inout Tree
    ) throws(MappingError) {
        let first = PhysicalAddress(start)
        try tree.tables.map(
            first..<first.advanced(by: byteCount), at: VirtualAddress(start), for: use, tablesFrom: &tree.source)
    }
}
