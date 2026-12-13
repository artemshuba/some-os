/// A first-fit heap over regions of memory it is given.
///
/// An instance, not a global: the kernel has one, and a typed domain can later have its own and be
/// accounted or torn down by it. Because `free` gets no size, every block carries a header:
///
/// ```
/// region  [ header, 32 bytes: next region | byte count | run's first frame | run's frame count ]
///         [ block ][ block ] ...
/// block   [ header, 16 bytes: byte count, bit 0 = in use | check word ][ payload ... ]
/// free    the payload's first word links to the next free block
/// ```
///
/// Block sizes are multiples of 16, at least 32, and payloads are 16-byte aligned. One free list,
/// singly linked in address order, serves the whole heap. Allocation is first fit and splits a
/// block when the rest is at least a block; freeing merges with the neighbours it touches. Both are
/// linear in the number of free blocks.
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

    /// The size of a block's header: its size word and its check word.
    private static let blockHeaderBytes = 16

    /// A block's header words.
    private static let sizeOffset = 0
    private static let checkOffset = 8

    /// The granule of block sizes and payload addresses.
    private static let granule = 16

    /// The smallest block: a header and a payload large enough for the free list's link.
    private static let minimumBlockBytes = 32

    /// Bit 0 of the size word: the block is given out.
    private static let inUseBit: UInt64 = 1

    /// What a block's check word is: its header's address, exclusive-or this constant. A pointer
    /// the heap did not give out finds anything else there.
    private static let checkConstant: UInt64 = 0x5357_4946_544f_5321

    /// The alignments a caller may ask for.
    private static let alignments = 8...4096

    // MARK: - State

    /// The regions, most recent first, linked through their headers.
    private var firstRegion: UnsafeMutableRawPointer? = nil

    /// The lowest free block's header, or nil.
    private var firstFree: UnsafeMutableRawPointer? = nil

    private var regionCount = 0
    private var byteCount = 0
    private var bytesInUse = 0

    /// How much memory the heap has and uses.
    public var statistics: HeapStatistics {
        HeapStatistics(regionCount: regionCount, byteCount: byteCount, bytesInUse: bytesInUse)
    }

    /// How many blocks are on the free list.
    var freeBlockCount: Int {
        var count = 0
        var candidate = unsafe firstFree

        while let block = unsafe candidate {
            count += 1
            unsafe candidate = Self.nextFree(after: block)
        }

        return count
    }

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

        let usableBytes = memory.count / Self.granule * Self.granule
        precondition(Int(bitPattern: base) % Self.granule == 0, "a heap region must be 16-byte aligned")
        precondition(usableBytes >= Self.regionHeaderBytes + Self.minimumBlockBytes, "a heap region is too small")

        let frames = run.relinquish()
        unsafe Self.store(firstRegion, at: base, Self.nextRegionOffset)
        unsafe Self.store(UInt64(usableBytes), at: base, Self.regionByteCountOffset)
        unsafe Self.store(frames.lowerBound.rawValue, at: base, Self.firstFrameOffset)
        unsafe Self.store(
            UInt64(frames.upperBound.rawValue - frames.lowerBound.rawValue) >> UInt64(PageGeometry.pageShift), at: base,
            Self.frameCountOffset)
        unsafe firstRegion = base

        let block = unsafe base + Self.regionHeaderBytes
        unsafe Self.setHeader(of: block, size: usableBytes - Self.regionHeaderBytes, inUse: false)
        unsafe insertFree(block)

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
        precondition(Self.alignments.contains(alignment) && alignment & (alignment - 1) == 0, "bad heap alignment")
        precondition(byteCount >= 0, "a heap request cannot be negative")

        let payloadBytes = Self.roundUp(max(byteCount, Self.granule), to: Self.granule)
        let wanted = Self.blockHeaderBytes + payloadBytes
        var previous: UnsafeMutableRawPointer? = nil
        var candidate = unsafe firstFree

        while let block = unsafe candidate {
            if let header = unsafe placement(in: block, wanting: wanted, alignment: alignment) {
                return unsafe take(header, wanting: wanted, from: block, after: previous)
            }

            unsafe previous = block
            unsafe candidate = Self.nextFree(after: block)
        }

        return nil
    }

    /// Takes back the block whose payload starts at `pointer`.
    ///
    /// - Important: Traps on a pointer the heap did not give out, or gave out and already took back,
    ///   so a double free or a foreign pointer stops the kernel instead of corrupting the list.
    public mutating func deallocate(_ pointer: UnsafeMutableRawPointer) {
        let block: UnsafeMutableRawPointer

        do {
            unsafe block = try checkedBlock(of: pointer)
        } catch {
            switch error {
            case .notFromThisHeap: preconditionFailure("the heap was given a pointer it did not hand out")
            case .alreadyFree: preconditionFailure("the heap was given back a block twice")
            }
        }

        let size = unsafe Self.size(of: block)
        unsafe Self.setHeader(of: block, size: size, inUse: false)
        bytesInUse -= size
        unsafe insertFree(block)
    }

    // MARK: - Checks

    /// The header of the in-use block whose payload is `pointer`, or why there is none.
    func checkedBlock(of pointer: UnsafeMutableRawPointer) throws(HeapMisuse) -> UnsafeMutableRawPointer {
        let block = unsafe pointer - Self.blockHeaderBytes

        guard unsafe Self.load(at: block, Self.checkOffset) == Self.checkWord(for: block) else {
            throw .notFromThisHeap
        }

        guard unsafe Self.load(at: block, Self.sizeOffset) & Self.inUseBit != 0 else {
            throw .alreadyFree
        }

        return unsafe block
    }

    // MARK: - Block headers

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

    /// The check word a header at `block` must hold.
    private static func checkWord(for block: UnsafeMutableRawPointer) -> UInt64 {
        UInt64(UInt(bitPattern: block)) ^ checkConstant
    }

    /// The size of the block at `block`, its header included.
    private static func size(of block: UnsafeMutableRawPointer) -> Int {
        unsafe Int(load(at: block, sizeOffset) & ~inUseBit)
    }

    /// Writes a block's header: its size, whether it is in use, and its check word.
    private static func setHeader(of block: UnsafeMutableRawPointer, size: Int, inUse: Bool) {
        unsafe store(UInt64(size) | (inUse ? inUseBit : 0), at: block, sizeOffset)
        unsafe store(checkWord(for: block), at: block, checkOffset)
    }

    /// Spoils the check word of a header that is no longer a block's, so a stale pointer to it is
    /// refused.
    private static func forget(_ block: UnsafeMutableRawPointer) {
        unsafe store(0, at: block, checkOffset)
    }

    /// The free block after `block` on the list, or nil.
    private static func nextFree(after block: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer? {
        unsafe block.load(fromByteOffset: blockHeaderBytes, as: UnsafeMutableRawPointer?.self)
    }

    /// Links `block` to `next` on the free list.
    private static func setNextFree(of block: UnsafeMutableRawPointer, to next: UnsafeMutableRawPointer?) {
        unsafe store(next, at: block, blockHeaderBytes)
    }

    /// `value` rounded up to a multiple of `granule`, a power of two.
    private static func roundUp(_ value: Int, to granule: Int) -> Int {
        (value + granule - 1) & ~(granule - 1)
    }

    // MARK: - The free list

    /// Where a block of `wanted` bytes whose payload is `alignment`-aligned can start inside the
    /// free block `block`, or nil when it does not fit. The gap in front is zero or a whole block,
    /// so it can stay on the list.
    private func placement(
        in block: UnsafeMutableRawPointer,
        wanting wanted: Int,
        alignment: Int
    ) -> UnsafeMutableRawPointer? {
        let start = Int(bitPattern: block)
        let end = unsafe start + Self.size(of: block)
        var payload = Self.roundUp(start + Self.blockHeaderBytes, to: alignment)

        if payload - Self.blockHeaderBytes != start, payload - Self.blockHeaderBytes - start < Self.minimumBlockBytes {
            payload += Self.roundUp(Self.minimumBlockBytes, to: alignment)
        }

        let header = payload - Self.blockHeaderBytes
        return header + wanted <= end ? unsafe block + (header - start) : nil
    }

    /// Gives out a block of `wanted` bytes at `header`, inside the free block `block`, which
    /// follows `previous` on the list. A gap in front stays free in `block`'s place; a tail of a
    /// whole block or more is split off and stays free behind it.
    private mutating func take(
        _ header: UnsafeMutableRawPointer,
        wanting wanted: Int,
        from block: UnsafeMutableRawPointer,
        after previous: UnsafeMutableRawPointer?
    ) -> UnsafeMutableRawPointer {
        let end = unsafe block + Self.size(of: block)
        let next = unsafe Self.nextFree(after: block)
        var before = unsafe previous

        // The gap in front keeps `block`'s header and place on the list.
        if unsafe header != block {
            unsafe Self.setHeader(of: block, size: header - block, inUse: false)
            unsafe before = block
        }

        var size = unsafe end - header
        var after = unsafe next

        // A tail long enough to be a block goes back on the list between the gap and `next`.
        if size - wanted >= Self.minimumBlockBytes {
            let tail = unsafe header + wanted
            unsafe Self.setHeader(of: tail, size: size - wanted, inUse: false)
            unsafe Self.setNextFree(of: tail, to: next)
            unsafe after = tail
            size = wanted
        }

        unsafe link(before, to: after)
        unsafe Self.setHeader(of: header, size: size, inUse: true)
        bytesInUse += size
        return unsafe header + Self.blockHeaderBytes
    }

    /// Puts the free block `block` on the list in address order, merging it with the free block
    /// after it and the one before it when they touch.
    private mutating func insertFree(_ block: UnsafeMutableRawPointer) {
        var previous: UnsafeMutableRawPointer? = nil
        var next = unsafe firstFree

        while let candidate = unsafe next, unsafe candidate < block {
            unsafe previous = candidate
            unsafe next = Self.nextFree(after: candidate)
        }

        // Merge with the next block when this one ends where it starts.
        if let following = unsafe next, unsafe block + Self.size(of: block) == following {
            unsafe Self.setHeader(of: block, size: Self.size(of: block) + Self.size(of: following), inUse: false)
            unsafe next = Self.nextFree(after: following)
            unsafe Self.forget(following)
        }

        unsafe Self.setNextFree(of: block, to: next)

        // Merge with the previous block when it ends where this one starts.
        if let preceding = unsafe previous, unsafe preceding + Self.size(of: preceding) == block {
            unsafe Self.setHeader(of: preceding, size: Self.size(of: preceding) + Self.size(of: block), inUse: false)
            unsafe Self.setNextFree(of: preceding, to: next)
            unsafe Self.forget(block)
        } else {
            unsafe link(previous, to: block)
        }
    }

    /// Makes `next` follow `previous` on the list, or start it when `previous` is nil.
    private mutating func link(_ previous: UnsafeMutableRawPointer?, to next: UnsafeMutableRawPointer?) {
        if let previous = unsafe previous {
            unsafe Self.setNextFree(of: previous, to: next)
        } else {
            unsafe firstFree = next
        }
    }
}
