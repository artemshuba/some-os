import Testing

@testable import Support

/// The page frame allocator against a model: first fit, runs across words of the bitmap,
/// exhaustion, and counts that always agree with the frames handed out.
@Suite struct PageFrameAllocatorTests {
    /// Where the sample memory starts: a page boundary, as RAM does on QEMU's `virt`.
    private static let base = PhysicalAddress(0x4000_0000)

    /// The size of one frame.
    private static let page = PageGeometry.pageByteCount

    /// The frames of the sample memory: three words of the bitmap and part of a fourth.
    private static let frameCount = 200

    /// The sample memory.
    private static let memory = base..<base.advanced(by: UInt64(frameCount) * page)

    @Test func everyFrameStartsTaken() {
        withAllocator { allocator in
            #expect(allocator.frameCount == Self.frameCount)
            #expect(allocator.freeFrameCount == 0)
            #expect(throws: PageFrameError.outOfMemory) { try allocator.allocate(count: 1) }
        }
    }

    @Test func releasedFramesAreHandedOutLowestFirst() throws {
        try withAllocator { allocator in
            allocator.release(Self.frames(10..<20))
            allocator.release(Self.frames(30..<40))
            #expect(allocator.freeFrameCount == 20)

            let run = try allocator.allocate(count: 3)
            #expect(run.first == Self.address(10))
            #expect(run.count == 3)
            #expect(run.addresses == Self.frames(10..<13))
            #expect(allocator.freeFrameCount == 17)
            allocator.free(run)
            #expect(allocator.freeFrameCount == 20)
        }
    }

    @Test func aRunTooLongForTheFirstGapComesFromTheNext() throws {
        try withAllocator { allocator in
            allocator.release(Self.frames(10..<20))
            allocator.release(Self.frames(30..<45))

            let run = try allocator.allocate(count: 12)
            #expect(run.first == Self.address(30))
            allocator.free(run)
        }
    }

    @Test func aRunCanSpanSeveralWordsOfTheBitmap() throws {
        try withAllocator { allocator in
            allocator.release(Self.memory)

            let run = try allocator.allocate(count: 150)
            #expect(run.addresses == Self.frames(0..<150))
            #expect(allocator.freeFrameCount == 50)
            allocator.free(run)
        }
    }

    @Test func theLastFrameCanBeHandedOut() throws {
        try withAllocator { allocator in
            allocator.release(Self.frames(Self.frameCount - 1..<Self.frameCount))

            let run = try allocator.allocate(count: 1)
            #expect(run.first == Self.address(Self.frameCount - 1))
            allocator.free(run)
        }
    }

    @Test func exhaustionTakesNothing() throws {
        try withAllocator { allocator in
            allocator.release(Self.frames(0..<5))
            allocator.release(Self.frames(6..<10))

            #expect(throws: PageFrameError.outOfMemory) { try allocator.allocate(count: 6) }
            #expect(allocator.freeFrameCount == 9)

            let run = try allocator.allocate(count: 5)
            #expect(run.first == Self.address(0))
            allocator.free(run)
        }
    }

    @Test func aCountOutsideTheMemoryIsRefused() {
        withAllocator { allocator in
            allocator.release(Self.memory)

            #expect(throws: PageFrameError.invalidCount) { try allocator.allocate(count: 0) }
            #expect(throws: PageFrameError.invalidCount) { try allocator.allocate(count: -1) }
            #expect(throws: PageFrameError.invalidCount) { try allocator.allocate(count: Self.frameCount + 1) }
            #expect(allocator.freeFrameCount == Self.frameCount)
        }
    }

    @Test func freedFramesAreHandedOutAgain() throws {
        try withAllocator { allocator in
            allocator.release(Self.memory)

            let first = try allocator.allocate(count: 4)
            let second = try allocator.allocate(count: 4)
            #expect(second.first == Self.address(4))
            allocator.free(first)

            let again = try allocator.allocate(count: 4)
            #expect(again.first == Self.address(0))
            allocator.free(again)
            allocator.free(second)
            #expect(allocator.freeFrameCount == Self.frameCount)
        }
    }

    @Test func aTableFrameIsOneFrameKeptForGood() {
        withAllocator { allocator in
            allocator.release(Self.frames(7..<9))

            #expect(allocator.takeTableFrame() == Self.address(7))
            #expect(allocator.takeTableFrame() == Self.address(8))
            #expect(allocator.takeTableFrame() == nil)
            #expect(allocator.freeFrameCount == 0)
        }
    }

    @Test func theBitmapNeedsAWordPerSixtyFourFrames() {
        #expect(PageFrameAllocator.bitmapWordCount(managing: Self.memory) == 4)
        #expect(PageFrameAllocator.bitmapWordCount(managing: Self.frames(0..<64)) == 1)
        #expect(PageFrameAllocator.bitmapWordCount(managing: Self.frames(0..<65)) == 2)
        #expect(PageFrameAllocator.bitmapWordCount(managing: Self.base..<Self.base.advanced(by: 100)) == 0)
    }

    /// Random allocations and frees, checked after each step against a model that knows which
    /// frames are free: every run is the lowest free stretch long enough, and the counts agree.
    @Test func randomUseMatchesAModel() throws {
        try withAllocator { allocator in
            allocator.release(Self.memory)

            var model = [Bool](repeating: true, count: Self.frameCount)
            var held: [Range<PhysicalAddress>] = []
            var random = SplitMix(seed: 0x5eed)

            for _ in 0..<2000 {
                if held.isEmpty || random.next() % 3 != 0 {
                    let count = Int(random.next() % 16) + 1
                    let expected = Self.lowestFreeRun(of: count, in: model)

                    do throws(PageFrameError) {
                        let run = try allocator.allocate(count: count)
                        #expect(run.first == expected.map(Self.address))
                        held.append(run.relinquish())
                        for frame in Self.indices(of: held[held.count - 1]) { model[frame] = false }
                    } catch {
                        #expect(error == .outOfMemory)
                        #expect(expected == nil)
                    }
                } else {
                    let range = held.remove(at: Int(random.next() % UInt64(held.count)))
                    allocator.free(frames: range)
                    for frame in Self.indices(of: range) { model[frame] = true }
                }

                #expect(allocator.freeFrameCount == model.filter { $0 }.count)
            }

            for range in held {
                allocator.free(frames: range)
            }

            #expect(allocator.freeFrameCount == Self.frameCount)
        }
    }

    // MARK: - Helpers

    /// The address of frame `index` of the sample memory.
    private static func address(_ index: Int) -> PhysicalAddress {
        base.advanced(by: UInt64(index) * page)
    }

    /// The bytes of frames `indices` of the sample memory.
    private static func frames(_ indices: Range<Int>) -> Range<PhysicalAddress> {
        address(indices.lowerBound)..<address(indices.upperBound)
    }

    /// The frame indices of `addresses` in the sample memory.
    private static func indices(of addresses: Range<PhysicalAddress>) -> Range<Int> {
        Int(
            (addresses.lowerBound.rawValue - base.rawValue) / page)..<Int(
                (addresses.upperBound.rawValue - base.rawValue) / page)
    }

    /// The model's answer: the first index of the lowest run of `count` free frames.
    private static func lowestFreeRun(of count: Int, in free: [Bool]) -> Int? {
        var length = 0

        for index in free.indices {
            length = free[index] ? length + 1 : 0

            if length == count {
                return index - count + 1
            }
        }

        return nil
    }

    /// Runs `body` with an allocator over the sample memory, its bitmap in host memory.
    private func withAllocator(_ body: (inout PageFrameAllocator) throws -> Void) rethrows {
        let wordCount = PageFrameAllocator.bitmapWordCount(managing: Self.memory)
        let bitmap = UnsafeMutableBufferPointer<UInt64>.allocate(capacity: wordCount)
        defer { unsafe bitmap.deallocate() }

        var allocator = PageFrameAllocator(managing: Self.memory, bitmap: bitmap)
        try body(&allocator)
    }
}

/// A small, seeded random number generator, so a failing sequence repeats (Steele, Lea and Flood,
/// "Fast splittable pseudorandom number generators", OOPSLA 2014).
private struct SplitMix {
    /// The generator's state, advanced by a fixed odd constant each step.
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xbf58_476d_1ce4_e5b9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94d0_49bb_1331_11eb
        return mixed ^ (mixed >> 31)
    }
}
