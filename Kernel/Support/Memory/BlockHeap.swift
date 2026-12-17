/// A first-fit heap over memory it is given, which knows nothing of where that memory comes from.
///
/// The kernel's ``Heap`` keeps page frames beside it, and the heap of a program in a box
/// (``BoxHeap``) grows it in place. Because `free` gets no size, every block carries a header:
///
/// ```
/// block   [ header, 16 bytes: byte count, bit 0 = in use | check word ][ payload ... ]
/// free    the payload's first word links to the next free block
/// ```
///
/// Block sizes are multiples of 16, at least 32, and payloads are 16-byte aligned. One free list,
/// singly linked in address order, serves all the memory. Allocation is first fit and splits a
/// block when the rest is at least a block; freeing merges with the neighbours it touches. Both are
/// linear in the number of free blocks.
///
/// - Context: Whoever owns the instance, one caller at a time. Allocates nothing itself.
@safe
public struct BlockHeap: ~Copyable {
    // MARK: - Layout

    /// The granule of block sizes and payload addresses.
    public static let granule = 16

    /// The smallest block: a header and a payload large enough for the free list's link.
    public static let minimumBlockBytes = 32

    /// The alignments a caller may ask for; each is a power of two.
    public static let alignments = 8...4096

    /// The size of a block's header: its size word and its check word.
    private static let blockHeaderBytes = 16

    /// A block's header words.
    private static let sizeOffset = 0
    private static let checkOffset = 8

    /// The largest request. No machine has as much, and every sum of sizes and addresses the heap
    /// makes for a smaller one fits in an `Int`.
    private static let largestRequest = Int.max / 4

    /// Bit 0 of the size word: the block is given out.
    private static let inUseBit: UInt64 = 1

    /// What a block's check word is: its header's address, exclusive-or this constant. A pointer
    /// the heap did not give out finds anything else there.
    private static let checkConstant: UInt64 = 0x5357_4946_544f_5321

    // MARK: - State

    /// The lowest free block's header, or nil.
    private var firstFree: UnsafeMutableRawPointer? = nil

    /// The bytes of the blocks given out and not yet taken back, their headers included.
    public private(set) var bytesInUse = 0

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

    /// An empty heap. It gives out nothing until it has memory.
    public init() {}

    /// Whether a caller may ask for a payload at a multiple of `alignment`.
    static func accepts(alignment: Int) -> Bool {
        alignments.contains(alignment) && alignment & (alignment - 1) == 0
    }

    // MARK: - Memory

    /// Adds `memory` as one free block, merged with the free blocks it touches: memory added right
    /// after the heap's last free block makes that block larger.
    ///
    /// - Important: `memory` must be readable and writable, 16-byte aligned, a multiple of 16 bytes
    ///   long, at least ``minimumBlockBytes``, and used by nothing else for as long as the heap
    ///   lives. Traps otherwise.
    public mutating func add(_ memory: UnsafeMutableRawBufferPointer) {
        guard let block = memory.baseAddress else {
            preconditionFailure("a heap's memory must exist")
        }

        precondition(Int(bitPattern: block) % Self.granule == 0, "a heap's memory must be 16-byte aligned")
        precondition(memory.count % Self.granule == 0, "a heap's memory must be whole granules")
        precondition(memory.count >= Self.minimumBlockBytes, "a heap's memory is too small")

        unsafe Self.setHeader(of: block, size: memory.count, inUse: false)
        unsafe insertFree(block)
    }

    /// How many bytes must be added at `end`, the end of the heap's memory, before a block for
    /// `byteCount` bytes at a multiple of `alignment` fits there, the free block that ends at `end`
    /// counted in. Nil for a request no memory could fit.
    ///
    /// - Important: `alignment` must be one the heap accepts. Traps otherwise.
    func missingByteCount(
        toFit byteCount: Int,
        alignment: Int,
        before end: UnsafeMutableRawPointer
    ) -> Int? {
        guard let wanted = Self.blockBytes(holding: byteCount, alignment: alignment) else {
            return nil
        }

        var start = Int(bitPattern: end)
        var candidate = unsafe firstFree

        while let block = unsafe candidate {
            if unsafe block + Self.size(of: block) == end {
                start = Int(bitPattern: block)
            }

            unsafe candidate = Self.nextFree(after: block)
        }

        return max(0, Self.headerAddress(from: start, alignment: alignment) + wanted - Int(bitPattern: end))
    }

    // MARK: - Allocating

    /// A payload of at least `byteCount` bytes at a multiple of `alignment`, or nil when no free
    /// block fits: the caller adds memory and asks again.
    ///
    /// - Important: `alignment` must be a power of two from 8 to 4096. Traps otherwise, or for a
    ///   negative `byteCount`.
    public mutating func allocate(byteCount: Int, alignment: Int) -> UnsafeMutableRawPointer? {
        guard let wanted = Self.blockBytes(holding: byteCount, alignment: alignment) else {
            return nil
        }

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

    /// Takes back the block whose payload starts at `pointer`. Refuses a pointer the heap did not give
    /// out, or gave out and already took back, and changes nothing then: whoever owns the heap
    /// decides how to stop.
    public mutating func deallocate(_ pointer: UnsafeMutableRawPointer) throws(HeapMisuse) {
        let block = try unsafe checkedBlock(of: pointer)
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

    /// The size of a block with a payload of `byteCount` bytes, or nil when no memory could hold it.
    /// Traps on an alignment the heap does not accept, or a negative `byteCount`.
    private static func blockBytes(holding byteCount: Int, alignment: Int) -> Int? {
        precondition(accepts(alignment: alignment), "bad heap alignment")
        precondition(byteCount >= 0, "a heap request cannot be negative")

        guard byteCount <= largestRequest else {
            return nil
        }

        return blockHeaderBytes + roundUp(max(byteCount, granule), to: granule)
    }

    /// The first address from `start`, where a free block may start, for the header of a block whose
    /// payload is `alignment`-aligned. The gap in front is zero or a whole block, so it can stay on
    /// the list.
    private static func headerAddress(from start: Int, alignment: Int) -> Int {
        var payload = roundUp(start + blockHeaderBytes, to: alignment)

        if payload - blockHeaderBytes != start, payload - blockHeaderBytes - start < minimumBlockBytes {
            payload += roundUp(minimumBlockBytes, to: alignment)
        }

        return payload - blockHeaderBytes
    }

    /// `value` rounded up to a multiple of `granule`, a power of two.
    private static func roundUp(_ value: Int, to granule: Int) -> Int {
        (value + granule - 1) & ~(granule - 1)
    }

    // MARK: - The free list

    /// Where a block of `wanted` bytes whose payload is `alignment`-aligned can start inside the
    /// free block `block`, or nil when it does not fit.
    private func placement(
        in block: UnsafeMutableRawPointer,
        wanting wanted: Int,
        alignment: Int
    ) -> UnsafeMutableRawPointer? {
        let start = Int(bitPattern: block)
        let end = unsafe start + Self.size(of: block)
        let header = Self.headerAddress(from: start, alignment: alignment)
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
