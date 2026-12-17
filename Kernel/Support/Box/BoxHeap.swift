/// The heap of a Swift program in a box: one ``BlockHeap`` over the pages the kernel maps at the end
/// of the box's heap, which only ever grows there.
///
/// Part of the program, not of the kernel: the program's runtime (`Programs/swift/runtime/`) is
/// compiled with it and makes the calls that map the pages. It lies here to share the kernel's
/// blocks and to be tested on the host.
///
/// New pages follow the old ones, so they join a free block at the end, and only the pages that are
/// missing are asked for. No page goes back before the box ends. A refusal changes nothing: what
/// was given out stays, and a smaller request may still fit.
///
/// - Context: The program's one thread. Allocates nothing itself.
@safe
public struct BoxHeap: ~Copyable {
    /// Maps that many pages of zeroes at the end of the box's heap, and returns the heap's new end, or
    /// nil when it is refused. For zero pages it returns the end as it is.
    public typealias Growth = (_ pageCount: Int) -> UnsafeMutableRawPointer?

    /// The bytes of a page, which the heap grows by.
    private static let pageBytes = Int(PageGeometry.pageByteCount)

    private var blocks = BlockHeap()

    /// The end of the heap's pages; nil until the first request needs one.
    private var end: UnsafeMutableRawPointer? = nil

    /// The bytes of the blocks given out and not yet taken back, their headers included.
    var bytesInUse: Int { blocks.bytesInUse }

    /// How many blocks are free.
    var freeBlockCount: Int { blocks.freeBlockCount }

    /// An empty heap. It asks for nothing until something is allocated.
    public init() {}

    /// A payload of at least `byteCount` bytes at a multiple of `alignment`, from the pages the heap
    /// has or from new ones `grow` maps. Throws when the alignment is not one of
    /// ``BlockHeap/alignments``, when `byteCount` is negative or too large, and when `grow` refuses.
    public mutating func allocate(
        byteCount: Int,
        alignment: Int,
        growingWith grow: Growth
    ) throws(BoxHeapRefusal) -> UnsafeMutableRawPointer {
        guard BlockHeap.accepts(alignment: alignment) else {
            throw .badAlignment
        }

        // The size is C's unsigned one, so the upper half of its values arrives as negative.
        guard byteCount >= 0 else {
            throw .outOfMemory
        }

        if let pointer = unsafe blocks.allocate(byteCount: byteCount, alignment: alignment) {
            return unsafe pointer
        }

        try unsafe extend(toFit: byteCount, alignment: alignment, growingWith: grow)

        guard let pointer = unsafe blocks.allocate(byteCount: byteCount, alignment: alignment) else {
            preconditionFailure("the pages asked for do not hold the block they were asked for")
        }

        return unsafe pointer
    }

    /// Takes back the block whose payload starts at `pointer`. Refuses a pointer the heap did not give
    /// out, or already took back, and changes nothing then.
    public mutating func deallocate(_ pointer: UnsafeMutableRawPointer) throws(HeapMisuse) {
        try unsafe blocks.deallocate(pointer)
    }

    /// Adds the pages a block for `byteCount` bytes at a multiple of `alignment` still needs at the
    /// heap's end.
    private mutating func extend(
        toFit byteCount: Int,
        alignment: Int,
        growingWith grow: Growth
    ) throws(BoxHeapRefusal) {
        // The first request asks where the heap starts.
        guard let oldEnd = unsafe end ?? grow(0) else {
            throw .outOfMemory
        }

        unsafe end = oldEnd

        guard
            let missing = unsafe blocks.missingByteCount(toFit: byteCount, alignment: alignment, before: oldEnd),
            let newEnd = unsafe grow((missing + Self.pageBytes - 1) / Self.pageBytes)
        else {
            throw .outOfMemory
        }

        // The pages between the two ends are new, zeroed, and the heap's alone.
        unsafe blocks.add(UnsafeMutableRawBufferPointer(start: oldEnd, count: newEnd - oldEnd))
        unsafe end = newEnd
    }
}
