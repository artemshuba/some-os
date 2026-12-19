import Testing

@testable import Support

/// The heap over host memory: alignment, splitting and merging, blocks that keep their bytes and
/// never overlap, and the refusal of a pointer given back twice or never given out.
@Suite struct HeapTests {
    /// The size of one sample region: 16 pages.
    private static let regionBytes = 16 * Int(PageGeometry.pageByteCount)

    /// The alignment of the sample regions' memory: a page, as page frames are.
    private static let regionAlignment = Int(PageGeometry.pageByteCount)

    /// The bytes a region's header takes.
    private static let regionHeaderBytes = 32

    /// The bytes a block's header takes.
    private static let blockHeaderBytes = 16

    /// The alignments the tests ask for: every one the heap accepts.
    private static let alignments = [8, 16, 32, 64, 128, 256, 512, 1024, 2048, 4096]

    @Test func anEmptyHeapGivesOutNothing() {
        var heap = Heap()
        #expect(Self.refuses(1, alignment: 16, in: &heap))
        #expect(Self.statistics(of: heap) == HeapStatistics(regionCount: 0, byteCount: 0, bytesInUse: 0))
    }

    @Test func aRegionIsOneFreeBlock() {
        withHeap(regions: 1) { heap in
            #expect(
                Self.statistics(of: heap) == HeapStatistics(regionCount: 1, byteCount: Self.regionBytes, bytesInUse: 0))
            #expect(Self.freeBlocks(of: heap) == 1)
        }
    }

    @Test func blocksAreSplitAndCountedWithTheirHeaders() throws {
        try withHeap(regions: 1) { heap in
            let first = try Self.allocate(1, alignment: 8, from: &heap)
            let second = try Self.allocate(40, alignment: 16, from: &heap)

            // A one-byte request takes the smallest block; the next block follows it at once.
            #expect(second - first == 32)
            #expect(Self.statistics(of: heap).bytesInUse == 32 + 64)
            #expect(Self.freeBlocks(of: heap) == 1)

            heap.deallocate(first)
            heap.deallocate(second)
            #expect(Self.statistics(of: heap).bytesInUse == 0)
            #expect(Self.freeBlocks(of: heap) == 1)
        }
    }

    @Test func payloadsHonourEveryAlignment() throws {
        try withHeap(regions: 1) { heap in
            for alignment in Self.alignments {
                let pointer = try Self.allocate(24, alignment: alignment, from: &heap)
                #expect(Int(bitPattern: pointer) % alignment == 0)
                #expect(Int(bitPattern: pointer) % 16 == 0)
            }
        }
    }

    @Test func aGapInFrontOfAnAlignedBlockIsFreeAgain() throws {
        try withHeap(regions: 1) { heap in
            let small = try Self.allocate(16, alignment: 16, from: &heap)
            let aligned = try Self.allocate(16, alignment: 4096, from: &heap)

            // The gap between the two is a free block, which the next small request takes.
            #expect(Self.freeBlocks(of: heap) == 2)
            let next = try Self.allocate(16, alignment: 16, from: &heap)
            #expect(next == small + 32)
            #expect(next < aligned)

            for pointer in [small, aligned, next] { heap.deallocate(pointer) }
            #expect(Self.freeBlocks(of: heap) == 1)
        }
    }

    @Test func freedNeighboursMergeInEitherOrder() throws {
        try withHeap(regions: 1) { heap in
            var blocks: [UnsafeMutableRawPointer] = []
            for _ in 0..<4 { blocks.append(try Self.allocate(100, alignment: 16, from: &heap)) }

            // Freeing 1 and 3 leaves two holes; 2 then joins both into one, and 0 joins that.
            heap.deallocate(blocks[1])
            heap.deallocate(blocks[3])
            #expect(Self.freeBlocks(of: heap) == 2)
            heap.deallocate(blocks[2])
            #expect(Self.freeBlocks(of: heap) == 1)
            heap.deallocate(blocks[0])
            #expect(Self.freeBlocks(of: heap) == 1)
            #expect(Self.statistics(of: heap).bytesInUse == 0)
        }
    }

    @Test func aRequestTooLargeForAnyBlockGetsNil() {
        withHeap(regions: 1) { heap in
            #expect(Self.refuses(Self.regionBytes, alignment: 16, in: &heap))
            #expect(Self.statistics(of: heap).bytesInUse == 0)
        }
    }

    @Test func aWholeRegionCanBeGivenOut() throws {
        try withHeap(regions: 1) { heap in
            let payload = Self.regionBytes - Self.regionHeaderBytes - Self.blockHeaderBytes
            let pointer = try Self.allocate(payload, alignment: 16, from: &heap)
            #expect(Self.freeBlocks(of: heap) == 0)
            #expect(Self.refuses(1, alignment: 8, in: &heap))
            heap.deallocate(pointer)
            #expect(Self.freeBlocks(of: heap) == 1)
        }
    }

    @Test func aBlockGivenBackTwiceIsRefused() throws {
        try withHeap(regions: 1) { heap in
            let kept = try Self.allocate(16, alignment: 16, from: &heap)
            let freed = try Self.allocate(16, alignment: 16, from: &heap)
            let after = try Self.allocate(16, alignment: 16, from: &heap)
            #expect(Self.misuse(of: freed, in: heap) == nil)

            // With both neighbours in use the freed block keeps its header, marked free.
            heap.deallocate(freed)
            #expect(Self.misuse(of: freed, in: heap) == .alreadyFree)

            // Merged into a neighbour, its header is no longer a block's at all.
            heap.deallocate(after)
            #expect(Self.misuse(of: after, in: heap) == .notFromThisHeap)
            heap.deallocate(kept)
        }
    }

    @Test func aPointerTheHeapDidNotGiveOutIsRefused() throws {
        try withHeap(regions: 1) { heap in
            let pointer = try Self.allocate(64, alignment: 16, from: &heap)
            // The heap reads the start of the payload as a header for the interior pointer.
            pointer.initializeMemory(as: UInt8.self, repeating: 0, count: 64)
            #expect(Self.misuse(of: pointer + 16, in: heap) == .notFromThisHeap)

            let foreign = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 16)
            defer { foreign.deallocate() }
            foreign.initializeMemory(as: UInt8.self, repeating: 0, count: 64)
            #expect(Self.misuse(of: foreign + 16, in: heap) == .notFromThisHeap)
        }
    }

    @Test func endingGivesBackEveryRegionsFramesWithBlocksInUse() {
        let memory = (0..<2).map { _ in
            UnsafeMutableRawPointer.allocate(byteCount: Self.regionBytes, alignment: Self.regionAlignment)
        }
        defer { for region in memory { region.deallocate() } }

        var heap = Heap()

        for region in memory {
            let first = PhysicalAddress(UInt64(UInt(bitPattern: region)))
            let run = PageFrameRun(first: first, count: Self.regionBytes / Self.regionAlignment)
            heap.addRegion(UnsafeMutableRawBufferPointer(start: region, count: Self.regionBytes), backedBy: run)
        }

        let block = heap.allocate(byteCount: 100, alignment: 16)
        #expect(block != nil)
        var given: [Range<PhysicalAddress>] = []
        heap.end { run in given.append(run.relinquish()) }

        let expected = memory.reversed().map { region in
            let first = PhysicalAddress(UInt64(UInt(bitPattern: region)))
            return first..<first.advanced(by: UInt64(Self.regionBytes))
        }
        #expect(given == expected)
    }

    @Test func randomUseMatchesAModel() {
        withHeap(regions: 3) { heap in
            var live: [LiveBlock] = []
            var random = SplitMix(seed: 0x4ea9)
            var nextFill: UInt8 = 1

            for _ in 0..<5000 {
                if live.isEmpty || random.next() % 5 < 3 {
                    let byteCount = Int(random.next() % 1500)
                    let alignment = Self.alignments[Int(random.next() % UInt64(Self.alignments.count))]
                    guard let pointer = heap.allocate(byteCount: byteCount, alignment: alignment) else {
                        continue
                    }

                    #expect(Int(bitPattern: pointer) % alignment == 0)
                    let block = LiveBlock(pointer: pointer, byteCount: byteCount, fill: nextFill)
                    #expect(!live.contains { $0.overlaps(block) })
                    block.fillPayload()
                    live.append(block)
                    nextFill = nextFill == .max ? 1 : nextFill + 1
                } else {
                    let block = live.remove(at: Int(random.next() % UInt64(live.count)))
                    #expect(block.payloadIsIntact())
                    heap.deallocate(block.pointer)
                }
            }

            for block in live {
                #expect(block.payloadIsIntact())
                heap.deallocate(block.pointer)
            }

            // Regions start with their own header, so blocks of two regions never touch: each
            // region is one free block again.
            #expect(Self.statistics(of: heap).bytesInUse == 0)
            #expect(Self.freeBlocks(of: heap) == Self.statistics(of: heap).regionCount)
        }
    }

    /// What `heap` gives out for `byteCount` bytes at `alignment`; fails the test on nil.
    private static func allocate(
        _ byteCount: Int,
        alignment: Int,
        from heap: inout Heap
    ) throws -> UnsafeMutableRawPointer {
        let pointer = heap.allocate(byteCount: byteCount, alignment: alignment)
        return try #require(pointer)
    }

    /// Whether `heap` has no block for `byteCount` bytes at `alignment`.
    private static func refuses(_ byteCount: Int, alignment: Int, in heap: inout Heap) -> Bool {
        heap.allocate(byteCount: byteCount, alignment: alignment) == nil
    }

    /// Why `heap` would refuse `pointer` back, or nil when it would take it.
    private static func misuse(of pointer: UnsafeMutableRawPointer, in heap: borrowing Heap) -> HeapMisuse? {
        do throws(HeapMisuse) {
            _ = try heap.checkedBlock(of: pointer)
            return nil
        } catch {
            return error
        }
    }

    /// The statistics of `heap`, read outside the test macros, which cannot take a noncopyable value.
    private static func statistics(of heap: borrowing Heap) -> HeapStatistics {
        heap.statistics
    }

    /// The free blocks of `heap`.
    private static func freeBlocks(of heap: borrowing Heap) -> Int {
        heap.freeBlockCount
    }

    /// Runs `body` with a heap of `regions` sample regions, each 16 pages of host memory.
    private func withHeap(regions: Int, _ body: (inout Heap) throws -> Void) rethrows {
        let memory = (0..<regions).map { _ in
            UnsafeMutableRawPointer.allocate(byteCount: Self.regionBytes, alignment: Self.regionAlignment)
        }
        defer { for region in memory { region.deallocate() } }

        var heap = Heap()

        for region in memory {
            let first = PhysicalAddress(UInt64(UInt(bitPattern: region)))
            let run = PageFrameRun(first: first, count: Self.regionBytes / Self.regionAlignment)
            heap.addRegion(UnsafeMutableRawBufferPointer(start: region, count: Self.regionBytes), backedBy: run)
        }

        try body(&heap)
    }
}

/// A block the random test holds, with the byte it filled the payload with.
private struct LiveBlock {
    let pointer: UnsafeMutableRawPointer
    let byteCount: Int
    let fill: UInt8

    /// Whether the payloads of `self` and `other` share a byte.
    func overlaps(_ other: LiveBlock) -> Bool {
        let start = Int(bitPattern: pointer)
        let otherStart = Int(bitPattern: other.pointer)
        return start < otherStart + max(other.byteCount, 1) && otherStart < start + max(byteCount, 1)
    }

    /// Writes `fill` over the whole payload.
    func fillPayload() {
        pointer.initializeMemory(as: UInt8.self, repeating: fill, count: byteCount)
    }

    /// Whether every byte of the payload still holds `fill`.
    func payloadIsIntact() -> Bool {
        (0..<byteCount).allSatisfy { pointer.load(fromByteOffset: $0, as: UInt8.self) == fill }
    }
}
