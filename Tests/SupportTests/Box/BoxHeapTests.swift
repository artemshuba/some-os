import Testing

@testable import Support

/// The heap of a Swift program in a box, over host memory that grows as a box's heap does: what it
/// asks of the kernel, how new pages join old blocks, and how every refusal leaves it as it was.
@Suite struct BoxHeapTests {
    /// The bytes of a page.
    private static let pageBytes = Int(PageGeometry.pageByteCount)

    /// The bytes a block's header takes.
    private static let blockHeaderBytes = 16

    /// The alignments the tests ask for: every one the heap accepts.
    private static let alignments = [8, 16, 32, 64, 128, 256, 512, 1024, 2048, 4096]

    @Test func nothingIsMappedBeforeTheFirstRequest() throws {
        let pages = GrowingPages(limit: 4)
        var heap = BoxHeap()
        #expect(pages.requests.isEmpty)

        _ = try Self.allocate(1, from: &heap, over: pages)
        #expect(pages.requests == [0, 1])
    }

    @Test func aRequestOfZeroBytesGetsABlockOfItsOwn() throws {
        let pages = GrowingPages(limit: 1)
        var heap = BoxHeap()
        let first = try Self.allocate(0, from: &heap, over: pages)
        let second = try Self.allocate(0, from: &heap, over: pages)
        #expect(first != second)

        try heap.deallocate(first)
        try heap.deallocate(second)
        #expect(Self.bytesInUse(of: heap) == 0)
    }

    @Test func payloadsHonourEveryAlignment() throws {
        let pages = GrowingPages(limit: 16)
        var heap = BoxHeap()

        for alignment in Self.alignments {
            let pointer = try Self.allocate(24, alignment: alignment, from: &heap, over: pages)
            #expect(Int(bitPattern: pointer) % alignment == 0)
        }
    }

    @Test func aBadAlignmentIsRefusedBeforeAnythingIsMapped() {
        let pages = GrowingPages(limit: 4)
        var heap = BoxHeap()

        for alignment in [Int.min, -8, 0, 1, 4, 24, 8192] {
            #expect(Self.refusal(of: 16, alignment: alignment, in: &heap, over: pages) == .badAlignment)
        }

        #expect(pages.requests.isEmpty)
    }

    @Test func aSizeNoMemoryCouldHoldIsRefused() throws {
        let pages = GrowingPages(limit: 4)
        var heap = BoxHeap()
        let kept = try Self.allocate(100, from: &heap, over: pages)

        for byteCount in [Int.max, Int.max - 15, Int.max / 2, -1, Int.min] {
            #expect(Self.refusal(of: byteCount, alignment: 4096, in: &heap, over: pages) == .outOfMemory)
        }

        // None of them was worth a call.
        #expect(pages.requests == [0, 1])
        try heap.deallocate(kept)
    }

    @Test func newPagesJoinTheFreeBlockAtTheEnd() throws {
        let pages = GrowingPages(limit: 4)
        var heap = BoxHeap()
        let small = try Self.allocate(16, from: &heap, over: pages)

        // Most of the first page is free, so two pages more hold the block that crosses into them.
        let large = try Self.allocate(2 * Self.pageBytes, from: &heap, over: pages)
        #expect(pages.requests == [0, 1, 2])
        #expect(large == small + 32)

        try heap.deallocate(small)
        try heap.deallocate(large)
        #expect(Self.freeBlocks(of: heap) == 1)

        // The three pages are one block now, so together they hold one payload.
        let whole = try Self.allocate(3 * Self.pageBytes - Self.blockHeaderBytes, from: &heap, over: pages)
        #expect(pages.requests == [0, 1, 2])
        #expect(whole == small)
    }

    @Test func aFullHeapGrowsByTheWholeRequest() throws {
        let pages = GrowingPages(limit: 4)
        var heap = BoxHeap()
        _ = try Self.allocate(Self.pageBytes - Self.blockHeaderBytes, from: &heap, over: pages)
        _ = try Self.allocate(Self.pageBytes - Self.blockHeaderBytes, from: &heap, over: pages)
        #expect(pages.requests == [0, 1, 1])
        #expect(Self.freeBlocks(of: heap) == 0)
    }

    @Test func aFirstGrowthRefusedLeavesAnEmptyHeapThatWorks() throws {
        let pages = GrowingPages(limit: 2)
        var heap = BoxHeap()
        #expect(Self.refusal(of: 2 * Self.pageBytes, in: &heap, over: pages) == .outOfMemory)
        #expect(Self.bytesInUse(of: heap) == 0)
        #expect(Self.freeBlocks(of: heap) == 0)

        _ = try Self.allocate(Self.pageBytes, from: &heap, over: pages)
        #expect(pages.requests == [0, 3, 2])
    }

    @Test func aLaterGrowthRefusedChangesNothing() throws {
        let pages = GrowingPages(limit: 2)
        var heap = BoxHeap()
        let kept = try Self.allocate(100, from: &heap, over: pages)
        kept.initializeMemory(as: UInt8.self, repeating: 0xa5, count: 100)
        let bytesInUse = Self.bytesInUse(of: heap)

        #expect(Self.refusal(of: 4 * Self.pageBytes, in: &heap, over: pages) == .outOfMemory)
        #expect(Self.bytesInUse(of: heap) == bytesInUse)
        #expect(Self.freeBlocks(of: heap) == 1)
        #expect((0..<100).allSatisfy { kept.load(fromByteOffset: $0, as: UInt8.self) == 0xa5 })

        // What is left still serves: a small request with no call, a larger one with the last page.
        let small = try Self.allocate(100, from: &heap, over: pages)
        let last = try Self.allocate(Self.pageBytes, from: &heap, over: pages)
        #expect(pages.requests == [0, 1, 4, 1])

        for pointer in [kept, small, last] { try heap.deallocate(pointer) }
        #expect(Self.bytesInUse(of: heap) == 0)
        #expect(Self.freeBlocks(of: heap) == 1)
    }

    @Test func aPointerGivenBackTwiceOrNeverGivenOutIsRefused() throws {
        let pages = GrowingPages(limit: 1)
        var heap = BoxHeap()
        let kept = try Self.allocate(64, from: &heap, over: pages)
        let freed = try Self.allocate(64, from: &heap, over: pages)
        let after = try Self.allocate(64, from: &heap, over: pages)
        try heap.deallocate(freed)
        let bytesInUse = Self.bytesInUse(of: heap)

        #expect(Self.misuse(of: freed, in: &heap) == .alreadyFree)
        kept.initializeMemory(as: UInt8.self, repeating: 0, count: 64)
        #expect(Self.misuse(of: kept + 16, in: &heap) == .notFromThisHeap)
        #expect(Self.bytesInUse(of: heap) == bytesInUse)

        try heap.deallocate(kept)
        try heap.deallocate(after)
        #expect(Self.freeBlocks(of: heap) == 1)
    }

    @Test func randomUseKeepsEveryByteAndGivesEverythingBack() throws {
        let pages = GrowingPages(limit: 39)
        var heap = BoxHeap()
        var live: [(pointer: UnsafeMutableRawPointer, byteCount: Int, fill: UInt8)] = []
        var random = SplitMix(seed: 0xb0c5)
        var refusalCount = 0

        for step in 0..<20_000 {
            if live.isEmpty || random.next() % 5 < 3 {
                let byteCount = Int(random.next() % 3000)
                let alignment = Self.alignments[Int(random.next() % UInt64(Self.alignments.count))]

                do throws(BoxHeapRefusal) {
                    let pointer = try heap.allocate(byteCount: byteCount, alignment: alignment) { pages.grow($0) }
                    let fill = UInt8(truncatingIfNeeded: step)
                    #expect(Int(bitPattern: pointer) % alignment == 0)
                    pointer.initializeMemory(as: UInt8.self, repeating: fill, count: byteCount)
                    live.append((pointer, byteCount, fill))
                } catch {
                    #expect(error == .outOfMemory)
                    refusalCount += 1
                }
            } else {
                // A byte another block wrote over shows here: every block has its own fill.
                let block = live.remove(at: Int(random.next() % UInt64(live.count)))
                #expect(
                    (0..<block.byteCount).allSatisfy {
                        block.pointer.load(fromByteOffset: $0, as: UInt8.self) == block.fill
                    })
                try heap.deallocate(block.pointer)
            }
        }

        #expect(refusalCount > 0, "the limit was never reached")
        for block in live { try heap.deallocate(block.pointer) }
        #expect(Self.bytesInUse(of: heap) == 0)
        #expect(Self.freeBlocks(of: heap) == 1)
    }

    /// What `heap` gives out for `byteCount` bytes at `alignment`, growing over `pages`.
    private static func allocate(
        _ byteCount: Int,
        alignment: Int = 16,
        from heap: inout BoxHeap,
        over pages: GrowingPages
    ) throws -> UnsafeMutableRawPointer {
        try heap.allocate(byteCount: byteCount, alignment: alignment) { pages.grow($0) }
    }

    /// Why `heap` gives out nothing for `byteCount` bytes at `alignment`, or nil when it does.
    private static func refusal(
        of byteCount: Int,
        alignment: Int = 16,
        in heap: inout BoxHeap,
        over pages: GrowingPages
    ) -> BoxHeapRefusal? {
        do throws(BoxHeapRefusal) {
            _ = try heap.allocate(byteCount: byteCount, alignment: alignment) { pages.grow($0) }
            return nil
        } catch {
            return error
        }
    }

    /// Why `heap` refuses `pointer` back, or nil when it took it.
    private static func misuse(of pointer: UnsafeMutableRawPointer, in heap: inout BoxHeap) -> HeapMisuse? {
        do throws(HeapMisuse) {
            try heap.deallocate(pointer)
            return nil
        } catch {
            return error
        }
    }

    /// The bytes in use of `heap`, read outside the test macros, which cannot take a noncopyable value.
    private static func bytesInUse(of heap: borrowing BoxHeap) -> Int {
        heap.bytesInUse
    }

    /// The free blocks of `heap`.
    private static func freeBlocks(of heap: borrowing BoxHeap) -> Int {
        heap.freeBlockCount
    }
}

/// Host memory that answers as the kernel's `growHeap` does: pages at one growing end, up to a limit,
/// and nothing changed by a refusal.
private final class GrowingPages {
    /// What was asked for, in order.
    private(set) var requests: [Int] = []

    private let memory: UnsafeMutableRawPointer
    private let limit: Int
    private var pageCount = 0

    init(limit: Int) {
        let pageBytes = Int(PageGeometry.pageByteCount)
        memory = .allocate(byteCount: limit * pageBytes, alignment: pageBytes)
        memory.initializeMemory(as: UInt8.self, repeating: 0, count: limit * pageBytes)
        self.limit = limit
    }

    deinit {
        memory.deallocate()
    }

    /// The end of the memory after `count` pages more, or nil when they pass the limit.
    func grow(_ count: Int) -> UnsafeMutableRawPointer? {
        requests.append(count)

        guard count <= limit - pageCount else {
            return nil
        }

        pageCount += count
        return memory + pageCount * Int(PageGeometry.pageByteCount)
    }
}
