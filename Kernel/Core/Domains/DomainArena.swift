import Support

/// A typed domain's heap: the page frames of one run, which hold every object, task and actor the
/// domain makes, and nothing anybody else made.
///
/// Nothing outside the domain points into it, so when the domain ends the run goes back whole, with
/// whatever is still in use (``KernelHeap/endArena(_:)``). Ending reads only the region's header,
/// which nothing writes after the region is added: a fault that abandons the domain's code in the
/// middle of an allocation may leave the blocks' headers half changed, never that one. The allocation hooks send a domain's
/// allocations here, and free into it by address (``KernelHeap``).
///
/// A class: the domain and the hooks share one, and the registry finds it by address.
///
/// - Context: Thread.
final class DomainArena {
    /// The heap over the run; nil once the arena has ended.
    private var heap: Heap?

    /// The addresses of the run, which a freed pointer and a job are checked against.
    let addresses: Range<UInt>

    /// The most bytes the domain has held at once, headers included.
    private(set) var peakBytesInUse = 0

    /// How many bytes the domain holds now, headers included.
    var bytesInUse: Int {
        heap?.statistics.bytesInUse ?? 0
    }

    init(heap: consuming Heap, addresses: Range<UInt>) {
        self.heap = .some(heap)
        self.addresses = addresses
    }

    /// A payload of `byteCount` bytes at a multiple of `alignment`, or nil when the arena is full or
    /// has ended.
    func allocate(byteCount: Int, alignment: Int) -> UnsafeMutableRawPointer? {
        let pointer = unsafe heap?.allocate(byteCount: byteCount, alignment: alignment)
        peakBytesInUse = max(peakBytesInUse, bytesInUse)
        return unsafe pointer ?? nil
    }

    /// Gives the block at `pointer`, which lies in the arena, back to it.
    func deallocate(_ pointer: UnsafeMutableRawPointer) {
        unsafe heap?.deallocate(pointer)
    }

    /// Ends the arena and hands `give` its page frames, with whatever it still held.
    func end(givingFramesTo give: (consuming PageFrameRun) -> Void) {
        heap.take()?.end(givingFramesTo: give)
    }
}
