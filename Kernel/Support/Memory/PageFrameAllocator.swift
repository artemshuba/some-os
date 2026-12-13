/// Which page frames of one stretch of physical memory are free: a bitmap, one bit a frame.
///
/// A set bit is a taken frame. It starts with every frame taken; the boot code then releases the
/// stretches nothing uses, so a frame that holds the kernel or the bitmap itself can never be
/// handed out. Runs are found first fit, from the lowest address.
///
/// - Context: Thread context or early boot, one caller at a time. Never interrupt context: a search
///   can take as long as the bitmap is. `free` and `release` trap on a frame that is not in the
///   state they expect, because that is a kernel bug, not an error to handle.
@safe
public struct PageFrameAllocator: ~Copyable, TableFrameSource {
    /// The number of frames one word of the bitmap covers.
    private static let framesPerWord = UInt64.bitWidth

    /// How many frames the allocator manages.
    public let frameCount: Int

    /// How many of them are free.
    public private(set) var freeFrameCount = 0

    /// The first frame's address; the stretch starts here, on a page.
    private let base: PhysicalAddress

    /// One bit per frame, then unused bits that stay set. Owned by whoever made the allocator, which
    /// keeps it alive and untouched for as long as the allocator lives.
    private let bitmap: UnsafeMutableBufferPointer<UInt64>

    /// Manages the whole pages inside `memory`, with every frame taken.
    ///
    /// - Important: `bitmap` must hold at least one bit per frame and outlive the allocator, and
    ///   nothing else may write it. Traps when it is too small or `memory` holds no whole page.
    public init(managing memory: Range<PhysicalAddress>, bitmap: UnsafeMutableBufferPointer<UInt64>) {
        guard let start = PageGeometry.roundUp(memory.lowerBound.rawValue) else {
            preconditionFailure("the managed memory must start below the end of the address space")
        }

        let end = PageGeometry.roundDown(memory.upperBound.rawValue)
        precondition(start < end, "the managed memory must hold a whole page")

        let frameCount = Int((end - start) >> PageGeometry.pageShift)
        precondition(bitmap.count * Self.framesPerWord >= frameCount, "the bitmap must hold a bit per frame")

        base = PhysicalAddress(start)
        unsafe self.bitmap = bitmap
        self.frameCount = frameCount

        for word in 0..<bitmap.count {
            unsafe bitmap[word] = .max
        }
    }

    /// The number of 64-bit words a bitmap for `memory` needs.
    public static func bitmapWordCount(managing memory: Range<PhysicalAddress>) -> Int {
        guard let start = PageGeometry.roundUp(memory.lowerBound.rawValue) else {
            return 0
        }

        let end = PageGeometry.roundDown(memory.upperBound.rawValue)
        let frames = start < end ? Int((end - start) >> PageGeometry.pageShift) : 0
        return (frames + framesPerWord - 1) / framesPerWord
    }

    // MARK: - Handing out

    /// Declares the frames of `addresses`, whole pages inside the managed memory, free.
    ///
    /// - Important: Boot only, for memory nothing uses. Traps if a frame in it is already free or
    ///   outside the managed memory.
    public mutating func release(_ addresses: Range<PhysicalAddress>) {
        free(frames: addresses)
    }

    /// The lowest run of `count` free frames, now taken.
    ///
    /// - Throws: ``PageFrameError/invalidCount`` for a count below one or above ``frameCount``;
    ///   ``PageFrameError/outOfMemory`` when no free run is that long. Nothing is taken then.
    public mutating func allocate(count: Int) throws(PageFrameError) -> PageFrameRun {
        guard count >= 1, count <= frameCount else {
            throw .invalidCount
        }

        guard count <= freeFrameCount, let first = firstFreeRun(of: count) else {
            throw .outOfMemory
        }

        for frame in first..<first + count {
            setTaken(frame, true)
        }

        freeFrameCount -= count
        return PageFrameRun(first: address(of: first), count: count)
    }

    /// Takes `run`'s frames back.
    ///
    /// - Important: Traps if a frame of the run is already free: the run did not come from this
    ///   allocator.
    public mutating func free(_ run: consuming PageFrameRun) {
        free(frames: run.relinquish())
    }

    /// The lowest run of `count` free frames, taken for good: nothing gives them back, so they come
    /// as plain addresses rather than as a ``PageFrameRun``.
    ///
    /// - Throws: as ``allocate(count:)``; nothing is taken then.
    public mutating func allocateForGood(count: Int) throws(PageFrameError) -> Range<PhysicalAddress> {
        try allocate(count: count).relinquish()
    }

    /// One free frame for a translation table, kept for good, or nil when none is left.
    public mutating func takeTableFrame() -> PhysicalAddress? {
        try? allocateForGood(count: 1).lowerBound
    }

    /// Marks the frames of `addresses` free. The one place frames become free, for ``release(_:)``
    /// and ``free(_:)``; internal so the host tests can return frames they hold as plain ranges.
    mutating func free(frames addresses: Range<PhysicalAddress>) {
        let frames = frameRange(of: addresses)

        for frame in frames {
            precondition(isTaken(frame), "a page frame was freed twice")
            setTaken(frame, false)
        }

        freeFrameCount += frames.count
    }

    // MARK: - The bitmap

    /// The bit of frame `index` within its word.
    private static func mask(of index: Int) -> UInt64 {
        1 << UInt64(index % framesPerWord)
    }

    /// The index of the first frame of the lowest run of `count` free frames, or nil.
    private func firstFreeRun(of count: Int) -> Int? {
        var runStart = 0
        var runLength = 0
        var frame = 0

        while frame < frameCount {
            // A word with every bit set holds no free frame: skip it whole.
            if frame % Self.framesPerWord == 0, unsafe bitmap[frame / Self.framesPerWord] == .max {
                frame += Self.framesPerWord
                runLength = 0
                continue
            }

            if isTaken(frame) {
                runLength = 0
            } else {
                if runLength == 0 {
                    runStart = frame
                }

                runLength += 1

                if runLength == count {
                    return runStart
                }
            }

            frame += 1
        }

        return nil
    }

    /// The frame indices `addresses` covers. Traps unless it is whole pages inside the managed
    /// memory.
    private func frameRange(of addresses: Range<PhysicalAddress>) -> Range<Int> {
        precondition(
            PageGeometry.isPageAligned(addresses.lowerBound.rawValue)
                && PageGeometry.isPageAligned(addresses.upperBound.rawValue),
            "page frames must be whole pages")
        precondition(addresses.lowerBound >= base, "page frames must lie inside the managed memory")

        let first = Int((addresses.lowerBound.rawValue - base.rawValue) >> PageGeometry.pageShift)
        let end = Int((addresses.upperBound.rawValue - base.rawValue) >> PageGeometry.pageShift)
        precondition(end <= frameCount, "page frames must lie inside the managed memory")
        return first..<end
    }

    /// The address of frame `index`.
    private func address(of index: Int) -> PhysicalAddress {
        base.advanced(by: UInt64(index) << PageGeometry.pageShift)
    }

    /// Whether frame `index` is taken.
    private func isTaken(_ index: Int) -> Bool {
        unsafe bitmap[index / Self.framesPerWord] & Self.mask(of: index) != 0
    }

    /// Marks frame `index` taken or free.
    private func setTaken(_ index: Int, _ taken: Bool) {
        if taken {
            unsafe bitmap[index / Self.framesPerWord] |= Self.mask(of: index)
        } else {
            unsafe bitmap[index / Self.framesPerWord] &= ~Self.mask(of: index)
        }
    }
}
