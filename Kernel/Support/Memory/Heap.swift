/// A first-fit heap over regions of memory it is given.
///
/// An instance, not a global: the kernel has one, and a typed domain can later have its own and be
/// accounted or torn down by it. Its blocks are a ``BlockHeap``'s; it adds the regions they lie in,
/// and keeps the page frames behind each:
///
/// ```
/// region  [ header, 32 bytes: next region | byte count | run's first frame | run's frame count ]
///         [ block ][ block ] ...
/// ```
///
/// A region's header lies before its first block, so blocks of two regions never touch.
///
/// - Context: Whoever owns the instance, one caller at a time. Allocates nothing itself.
@safe
public struct Heap: ~Copyable {
    // MARK: - Layout

    /// The size of a region's header: four 64-bit words.
    private static let regionHeaderBytes = 32

    /// A region's header words: the next region, the region's size, its frames.
    private static let nextRegionOffset = 0
    private static let regionByteCountOffset = 8
    private static let firstFrameOffset = 16
    private static let frameCountOffset = 24

    // MARK: - State

    /// The blocks of every region.
    private var blocks = BlockHeap()

    /// The regions, most recent first, linked through their headers.
    private var firstRegion: UnsafeMutableRawPointer? = nil

    private var regionCount = 0
    private var byteCount = 0

    /// How much memory the heap has and uses.
    public var statistics: HeapStatistics {
        HeapStatistics(regionCount: regionCount, byteCount: byteCount, bytesInUse: blocks.bytesInUse)
    }

    /// How many blocks are on the free list.
    var freeBlockCount: Int { blocks.freeBlockCount }

    /// An empty heap. It gives out nothing until it has a region.
    public init() {}

    // MARK: - Regions

    /// Adds `memory` to the heap as one free block. `run` is the page frames behind it: the heap
    /// keeps them, and records them in the region's header so a later version can give them back.
    ///
    /// - Important: `memory` must be readable and writable, 16-byte aligned, at least 64 bytes, and
    ///   used by nothing else for as long as the heap lives. Traps otherwise.
    public mutating func addRegion(_ memory: UnsafeMutableRawBufferPointer, backedBy run: consuming PageFrameRun) {
        guard let base = memory.baseAddress else {
            preconditionFailure("a heap region must have memory")
        }

        let usableBytes = memory.count / BlockHeap.granule * BlockHeap.granule
        precondition(Int(bitPattern: base) % BlockHeap.granule == 0, "a heap region must be 16-byte aligned")
        precondition(usableBytes >= Self.regionHeaderBytes + BlockHeap.minimumBlockBytes, "a heap region is too small")

        let frames = run.relinquish()
        unsafe Self.store(firstRegion, at: base, Self.nextRegionOffset)
        unsafe Self.store(UInt64(usableBytes), at: base, Self.regionByteCountOffset)
        unsafe Self.store(frames.lowerBound.rawValue, at: base, Self.firstFrameOffset)
        unsafe Self.store(
            UInt64(frames.upperBound.rawValue - frames.lowerBound.rawValue) >> UInt64(PageGeometry.pageShift), at: base,
            Self.frameCountOffset)
        unsafe firstRegion = base

        let blockBytes = usableBytes - Self.regionHeaderBytes
        unsafe blocks.add(
            UnsafeMutableRawBufferPointer(start: base + Self.regionHeaderBytes, count: blockBytes))

        regionCount += 1
        byteCount += usableBytes
    }

    /// Ends the heap and hands `give` the page frames of each region, most recent first, as the runs
    /// ``addRegion(_:backedBy:)`` was given. Blocks still in use go with their regions: the caller
    /// knows that nothing refers to them any more, as for a typed domain's arena once the domain has
    /// ended.
    public consuming func end(givingFramesTo give: (consuming PageFrameRun) -> Void) {
        var candidate = unsafe firstRegion

        while let region = unsafe candidate {
            // Read the header before the frames go: the next owner may write over them.
            unsafe candidate = region.load(fromByteOffset: Self.nextRegionOffset, as: UnsafeMutableRawPointer?.self)
            let first = PhysicalAddress(unsafe Self.load(at: region, Self.firstFrameOffset))
            let count = Int(unsafe Self.load(at: region, Self.frameCountOffset))
            give(PageFrameRun(first: first, count: count))
        }
    }

    // MARK: - Allocating

    /// A payload of at least `byteCount` bytes at a multiple of `alignment`, or nil when no free
    /// block fits: the caller adds a region and asks again.
    ///
    /// - Important: `alignment` must be a power of two from 8 to 4096. Traps otherwise, or for a
    ///   negative `byteCount`.
    public mutating func allocate(byteCount: Int, alignment: Int) -> UnsafeMutableRawPointer? {
        unsafe blocks.allocate(byteCount: byteCount, alignment: alignment)
    }

    /// Takes back the block whose payload starts at `pointer`.
    ///
    /// - Important: Traps on a pointer the heap did not give out, or gave out and already took back,
    ///   so a double free or a foreign pointer stops the kernel instead of corrupting the list.
    public mutating func deallocate(_ pointer: UnsafeMutableRawPointer) {
        do throws(HeapMisuse) {
            try unsafe blocks.deallocate(pointer)
        } catch {
            switch error {
            case .notFromThisHeap: preconditionFailure("the heap was given a pointer it did not hand out")
            case .alreadyFree: preconditionFailure("the heap was given back a block twice")
            }
        }
    }

    /// The header of the in-use block whose payload is `pointer`, or why there is none.
    func checkedBlock(of pointer: UnsafeMutableRawPointer) throws(HeapMisuse) -> UnsafeMutableRawPointer {
        try unsafe blocks.checkedBlock(of: pointer)
    }

    // MARK: - Region headers

    /// The word at `offset` bytes from `base`.
    private static func load(at base: UnsafeMutableRawPointer, _ offset: Int) -> UInt64 {
        unsafe base.load(fromByteOffset: offset, as: UInt64.self)
    }

    /// Writes `value` at `offset` bytes from `base`.
    private static func store(_ value: UInt64, at base: UnsafeMutableRawPointer, _ offset: Int) {
        unsafe base.storeBytes(of: value, toByteOffset: offset, as: UInt64.self)
    }

    /// Writes the pointer `value` at `offset` bytes from `base`; nil is stored as zero.
    private static func store(_ value: UnsafeMutableRawPointer?, at base: UnsafeMutableRawPointer, _ offset: Int) {
        unsafe base.storeBytes(of: value, toByteOffset: offset, as: UnsafeMutableRawPointer?.self)
    }
}
