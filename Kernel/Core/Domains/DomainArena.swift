import Support

/// A typed domain's heap: the page frames of one run, which hold every object, task and actor the
/// domain makes, and nothing anybody else made.
///
/// Nothing outside the domain points into it, so when the domain ends the run goes back whole, with
/// whatever is still in use (``KernelHeap/endArena(_:)``). Ending reads only the region's header,
/// which nothing writes after the region is added. The allocation hooks send a domain's
/// allocations here, and free into it by address (``KernelHeap``).
///
/// The domain's own code allocates and frees here without the kernel lock, while kernel code on
/// another core may free into the same arena, so every use of the heap takes the arena's own lock.
/// It is held for one heap call. Kernel callers already hold the kernel lock. Own code takes
/// only this lock, on the kernel stack at a raised depth, so a tick can arrive but cannot preempt
/// the holder. Neither path takes the kernel lock while holding the arena lock.
///
/// A class: the domain and the hooks share one, and the registry finds it by address.
///
/// - Context: Thread, holding the kernel lock or running the domain's own code.
final class DomainArena {
    /// The lock every use of ``heap`` takes.
    private let lock = SpinLock()

    /// The heap over the run; nil once the arena has ended.
    private var heap: Heap?

    /// The addresses of the run, which a freed pointer and a job are checked against.
    let addresses: Range<UInt>

    /// The most bytes the domain has held at once, headers included.
    private(set) var peakBytesInUse = 0

    /// How many bytes the domain holds now, headers included.
    var bytesInUse: Int {
        takeLock()
        defer { lock.release() }

        return unlockedBytesInUse
    }

    /// ``bytesInUse``, for a caller that holds the lock.
    private var unlockedBytesInUse: Int {
        heap?.statistics.bytesInUse ?? 0
    }

    init(heap: consuming Heap, addresses: Range<UInt>) {
        self.heap = .some(heap)
        self.addresses = addresses
    }

    /// A payload of `byteCount` bytes at a multiple of `alignment`, or nil when the arena is full or
    /// has ended.
    func allocate(byteCount: Int, alignment: Int) -> UnsafeMutableRawPointer? {
        takeLock()
        defer { lock.release() }

        let pointer = unsafe heap?.allocate(byteCount: byteCount, alignment: alignment)
        peakBytesInUse = max(peakBytesInUse, unlockedBytesInUse)
        return unsafe pointer ?? nil
    }

    /// Gives the block at `pointer`, which lies in the arena, back to it.
    func deallocate(_ pointer: UnsafeMutableRawPointer) {
        takeLock()
        defer { lock.release() }

        unsafe heap?.deallocate(pointer)
    }

    /// Ends the arena and hands `give` its page frames, with whatever it still held. The heap is
    /// taken out under the lock and ended after, so `give` runs without it.
    func end(givingFramesTo give: (consuming PageFrameRun) -> Void) {
        takeLock()
        let ended = heap.take()
        lock.release()

        ended?.end(givingFramesTo: give)
    }

    /// Takes the lock, halting meanwhile if another core panics.
    private func takeLock() {
        lock.acquire(whileSpinning: pauseOrHaltForPanic)
    }
}
