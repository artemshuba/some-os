import Arch
import Support

/// The kernel's heap and the memory it grows from. From ``start(with:)`` on it owns the machine's
/// memory: the page frames, the address space drivers map their registers in, and the thread-stack
/// region, from which it hands out thread stacks (``makeThreadStack()``).
///
/// Swift allocates through three C functions, the whole of the runtime's demand on the kernel for
/// classes, arrays, dictionaries and sets. They are defined in `KernelHeap+RuntimeHooks.swift` and
/// nowhere else, and only they call ``allocate(byteCount:alignment:)`` and ``deallocate(_:)``:
/// `posix_memalign` (``kernelAllocate(_:_:_:)``), `free` (``kernelDeallocate(_:)``) and
/// `arc4random_buf` (``kernelHashSeed(_:_:)``). Kernel code never calls them: it allocates by
/// writing Swift.
///
/// Who may allocate: thread context after ``start(with:)``, and nobody else. Before it, and in an
/// exception's handling, the two hooks panic; `make test-exception-paths` checks the second at
/// build time too.
enum KernelHeap {
    /// What the heap owns: the heap and the memory it grows from.
    private struct State: ~Copyable {
        /// The heap Swift's objects live in.
        var heap: Heap

        /// The page frames the heap grows from, and the address space.
        var memory: KernelMemory

        /// How many page frames typed domains' page buffers hold.
        var bufferPagesInUse = 0

        /// Adds a region of `pageCount` pages, taken from the page frames, to the heap.
        mutating func grow(pageCount: Int) {
            let run: PageFrameRun

            do {
                run = try memory.takePages(pageCount)
            } catch {
                panic(KernelHeap.outOfMemoryReason)
            }

            guard run.first.rawValue & KernelHeap.upperHalfBit == 0 else {
                panic(KernelHeap.upperHalfReason)
            }

            let bytes = unsafe memory.memory(of: run)
            unsafe heap.addRegion(bytes, backedBy: run)
        }
    }

    /// How many pages the heap grows by at least: 256 KiB, enough for the boot's demonstration in
    /// one region, and few enough regions that the free list stays short.
    private static let pagesPerGrowth = 64

    /// The smallest alignment the heap is asked for. Its payloads are 16-byte aligned anyway, and
    /// the runtime may ask for less than the heap accepts.
    private static let smallestAlignment = 16

    /// The bytes a region spends besides a payload: the region's header, the block's header, and the
    /// largest gap an alignment can leave in front of it, which the alignment itself adds to.
    private static let regionOverheadBytes = 32 + 16 + 32

    /// Bit 63 of an address, set in the upper half of the address space.
    ///
    /// Swift's runtime treats an object there as immortal and never frees it (spec 2.1, observed on
    /// 6.4.3), so the heap's memory must lie in the lower half, where the kernel's identity map puts
    /// it.
    private static let upperHalfBit: UInt64 = 1 << 63

    private static let earlyAllocationReason: StaticString = "allocation before the kernel heap exists"
    private static let earlyFreeReason: StaticString = "memory freed before the kernel heap exists"
    private static let exceptionAllocationReason: StaticString = "allocation in exception context"
    private static let exceptionFreeReason: StaticString = "memory freed in exception context"
    private static let outOfMemoryReason: StaticString = "the kernel heap is out of memory"
    private static let upperHalfReason: StaticString = "Swift heap objects must lie in the lower half"
    private static let startedTwiceReason: StaticString = "the kernel heap was started twice"
    private static let earlyThreadStackReason: StaticString = "thread stack wanted before the kernel heap exists"
    private static let exceptionThreadStackReason: StaticString = "thread stack wanted in exception context"
    private static let exceptionThreadStackReturnReason: StaticString = "thread stack returned in exception context"
    private static let exceptionBoxReason: StaticString = "box address space made or ended in exception context"
    private static let exceptionArenaReason: StaticString = "typed domain's arena made or ended in exception context"
    private static let exceptionBufferReason: StaticString = "page buffer taken or returned in exception context"

    /// The heap's state; nil until ``start(with:)``.
    ///
    /// The second variable the compiler cannot see is safe, exempted by hand. Its discipline:
    ///
    /// - it is written once, by ``start(with:)``, in thread context;
    /// - after that only the two hooks touch it, through ``allocate(byteCount:alignment:)`` and
    ///   ``deallocate(_:)``, the hand-outs of thread stacks, boxes' address spaces, arenas and page
    ///   buffers, and the readers of the statistics, all in thread context;
    /// - the hooks and the thread stacks' calls run only in thread context, which their first step
    ///   makes a checked fact;
    /// - each access holds the kernel lock and finishes before the thread gives it up.
    ///
    /// Threads keep the last clause true: a kernel thread leaves the CPU only where it asks to, never
    /// inside the heap. A tick preempts only a typed domain's own code, which allocates from its
    /// arena, and enters the kernel's heap only at the kernel's depth, where no tick preempts. Each
    /// use says which part makes it valid.
    nonisolated(unsafe) private static var state: State? = nil

    /// How much memory the heap has and uses; all zero before ``start(with:)``.
    ///
    /// - Context: Thread.
    static var statistics: HeapStatistics {
        // Valid by the discipline on `state`: a read in thread context.
        switch unsafe state {
        case .some(let current): current.heap.statistics
        case .none: HeapStatistics(regionCount: 0, byteCount: 0, bytesInUse: 0)
        }
    }

    /// How many page frames are still free for the heap to grow into; zero before
    /// ``start(with:)``.
    ///
    /// - Context: Thread.
    static var freePageCount: Int {
        // Valid by the discipline on `state`: a read in thread context.
        switch unsafe state {
        case .some(let current): current.memory.freePageCount
        case .none: 0
        }
    }

    /// How many thread stacks are handed out and not yet given back; zero before ``start(with:)``.
    ///
    /// - Context: Thread.
    static var threadStacksInUse: Int {
        // Valid by the discipline on `state`: a read in thread context.
        switch unsafe state {
        case .some(let current): current.memory.threadStacksInUse
        case .none: 0
        }
    }

    /// How many address space identifiers boxes hold; zero before ``start(with:)``.
    ///
    /// - Context: Thread.
    static var boxIdentifiersInUse: Int {
        // Valid by the discipline on `state`: a read in thread context.
        switch unsafe state {
        case .some(let current): current.memory.boxIdentifiersInUse
        case .none: 0
        }
    }

    /// How many page frames typed domains' page buffers hold; zero before ``start(with:)``.
    ///
    /// - Context: Thread.
    static var bufferPagesInUse: Int {
        // Valid by the discipline on `state`: a read in thread context.
        unsafe state?.bufferPagesInUse ?? 0
    }

    /// Moves `memory` in, adds the first region, and makes allocation legal.
    ///
    /// - Context: Thread, once, after the devices are claimed and before interrupts are unmasked.
    static func start(with memory: consuming KernelMemory) {
        // Valid by the discipline on `state`: this is its one write, in thread context.
        guard unsafe state == nil else {
            panic(startedTwiceReason)
        }

        var fresh = State(heap: Heap(), memory: memory)
        fresh.grow(pageCount: pagesPerGrowth)
        unsafe state = consume fresh
    }

    /// A stack for a new thread, from the thread-stack region of the memory the heap owns. Panics
    /// before ``start(with:)`` and in an exception's handling.
    ///
    /// - Throws: ``MemoryError/noFreeThreadStackSlot`` when every slot is in use, or an error of
    ///   mapping a slot's stack for the first time. Nothing is taken then.
    /// - Context: Thread; panics in any other.
    static func makeThreadStack() throws(MemoryError) -> ThreadStack {
        guard !ExceptionContext.isActive else {
            panic(exceptionThreadStackReason)
        }

        // Valid by the discipline on `state`: the check above makes this thread context.
        let stack = try unsafe state?.memory.makeThreadStack()

        guard let stack else {
            panic(earlyThreadStackReason)
        }

        return stack
    }

    /// Takes `stack` back for the next thread. Panics in an exception's handling.
    ///
    /// - Context: Thread; panics in any other.
    static func returnThreadStack(_ stack: consuming ThreadStack) {
        guard !ExceptionContext.isActive else {
            panic(exceptionThreadStackReturnReason)
        }

        // Valid by the discipline on `state`: the check above makes this thread context. A stack
        // exists only once the heap has started, so `state` is not nil.
        unsafe state?.memory.returnThreadStack(stack)
    }

    /// An empty address space for a box, over `pageCount` page frames of the memory the heap owns,
    /// with an address space identifier of its own. Panics in an exception's handling.
    ///
    /// - Throws: ``BoxError/noAddressSpaceIdentifier`` or ``BoxError/outOfFrames``, the latter also
    ///   before ``start(with:)``.
    /// - Context: Thread; panics in any other.
    static func makeBoxAddressSpace(pageCount: Int) throws(BoxError) -> BoxAddressSpace {
        guard !ExceptionContext.isActive else {
            panic(exceptionBoxReason)
        }

        // Valid by the discipline on `state`: the check above makes this thread context.
        switch try unsafe state?.memory.makeBoxAddressSpace(pageCount: pageCount) {
        case .some(let space): return space
        case .none: throw .outOfFrames
        }
    }

    /// Ends `space` and takes back its frames and its identifier. Panics in an exception's handling.
    ///
    /// - Context: Thread, the box's own, after the box's last run; panics in any other.
    static func endBoxAddressSpace(_ space: consuming BoxAddressSpace) {
        guard !ExceptionContext.isActive else {
            panic(exceptionBoxReason)
        }

        // Valid by the discipline on `state`: the check above makes this thread context. A box's
        // space exists only once the heap has started, so `state` is not nil.
        unsafe state?.memory.endBoxAddressSpace(space)
    }

    /// An arena for a typed domain: a heap of its own over one run of `pageCount` page frames of the
    /// memory the heap owns. Panics in an exception's handling.
    ///
    /// - Throws: ``BoxError/outOfFrames`` when no run is free, also before ``start(with:)``.
    /// - Context: Thread; panics in any other.
    static func makeArena(pageCount: Int) throws(BoxError) -> DomainArena {
        guard !ExceptionContext.isActive else {
            panic(exceptionArenaReason)
        }

        // Valid by the discipline on `state`: the check above makes this thread context.
        guard let run = try? unsafe state?.memory.takePages(pageCount) else {
            throw .outOfFrames
        }

        guard run.first.rawValue & upperHalfBit == 0 else {
            panic(upperHalfReason)
        }

        // Valid for the same reason; the run is the arena's alone from here on.
        let bytes = unsafe state?.memory.memory(of: run)

        guard let bytes = unsafe bytes, let base = bytes.baseAddress else {
            panic(earlyAllocationReason)
        }

        let addresses = UInt(bitPattern: base)..<UInt(bitPattern: base) + UInt(bytes.count)
        var heap = Heap()
        unsafe heap.addRegion(bytes, backedBy: run)
        return DomainArena(heap: heap, addresses: addresses)
    }

    /// Ends `arena` and takes its page frames back, with whatever it still held. Panics in an
    /// exception's handling.
    ///
    /// - Context: Thread, the domain's own, once nothing refers to the arena; panics in any other.
    static func endArena(_ arena: DomainArena) {
        guard !ExceptionContext.isActive else {
            panic(exceptionArenaReason)
        }

        // Valid by the discipline on `state`: the check above makes this thread context. An arena
        // exists only once the heap has started, so `state` is not nil.
        arena.end { run in unsafe state?.memory.returnPages(run) }
    }

    /// A run of `pageCount` page frames of the memory the heap owns, zeroed, for a typed domain's page
    /// buffer; nil when no run that long is free, also before ``start(with:)``. Panics in an
    /// exception's handling.
    ///
    /// - Context: Thread; panics in any other.
    static func takeBufferPages(_ pageCount: Int) -> PageFrameRun? {
        guard !ExceptionContext.isActive else {
            panic(exceptionBufferReason)
        }

        // Valid by the discipline on `state`: the check above makes this thread context.
        guard let run = try? unsafe state?.memory.takePages(pageCount) else {
            return nil
        }

        // Valid for the same reason; the run is the caller's alone from here on.
        unsafe state?.memory.memory(of: run).initializeMemory(as: UInt8.self, repeating: 0)
        unsafe state?.bufferPagesInUse += pageCount
        return run
    }

    /// Takes back the frames of a page buffer. Panics in an exception's handling.
    ///
    /// - Context: Thread; panics in any other.
    static func returnBufferPages(_ run: consuming PageFrameRun) {
        guard !ExceptionContext.isActive else {
            panic(exceptionBufferReason)
        }

        // Valid by the discipline on `state`: the check above makes this thread context. A buffer
        // exists only once the heap has started, so `state` is not nil.
        unsafe state?.bufferPagesInUse -= run.count
        unsafe state?.memory.returnPages(run)
    }

    /// A payload of `byteCount` bytes at a multiple of `alignment`, from the arena of the typed
    /// domain whose code is running, or else from the kernel's heap, growing it when no free block
    /// fits. Panics instead of failing: before ``start(with:)``, in an exception's handling, and when
    /// the memory is gone.
    ///
    /// - Context: Thread; panics in any other.
    static func allocate(byteCount: Int, alignment: Int) -> UnsafeMutableRawPointer {
        #if SELFTEST_EXCEPTION_MIGRATION
            ExceptionMigration.beginAllocation()
        #endif

        guard !ExceptionContext.isActive else {
            panic(exceptionAllocationReason)
        }

        // A domain's own code allocates from its arena, and a full arena ends that domain's job
        // (`OwnCode`), not the kernel.
        if OwnCode.isRunning {
            return unsafe OwnCode.allocate(byteCount: byteCount, alignment: max(alignment, smallestAlignment))
        }

        // Valid by the discipline on `state`: the check above makes this thread context.
        guard unsafe state != nil else {
            panic(earlyAllocationReason)
        }

        KernelLock.requireHeld()
        let alignment = max(alignment, smallestAlignment)

        // Valid for the same reason.
        if let pointer = unsafe state?.heap.allocate(byteCount: byteCount, alignment: alignment) {
            return unsafe pointer
        }

        let pageCount = max(pagesPerGrowth, pages(holding: byteCount + alignment + regionOverheadBytes))

        // Valid for the same reason.
        unsafe state?.grow(pageCount: pageCount)

        guard let pointer = unsafe state?.heap.allocate(byteCount: byteCount, alignment: alignment) else {
            panic(outOfMemoryReason)
        }

        return unsafe pointer
    }

    /// Gives the block at `pointer` back to the heap it came from: a typed domain's arena when one
    /// holds it, or else the kernel's. Panics in an exception's handling and before ``start(with:)``;
    /// the heap traps on a pointer it did not give out.
    ///
    /// A domain's own code frees its own blocks with no kernel entry. Anything else, a domain's code
    /// releasing a block of the kernel's included, is kernel code: a fault in it stops the kernel
    /// rather than leaving the kernel's heap half changed.
    ///
    /// - Context: Thread; panics in any other.
    static func deallocate(_ pointer: UnsafeMutableRawPointer) {
        guard !ExceptionContext.isActive else {
            panic(exceptionFreeReason)
        }

        if unsafe OwnCode.deallocate(pointer) {
            return
        }

        TypedDomain.asKernel {
            if let arena = DomainRegistry.owner(ofAddress: UInt(bitPattern: pointer))?.arena {
                unsafe arena.deallocate(pointer)
                return
            }

            // Valid by the discipline on `state`: the check above makes this thread context.
            guard unsafe state != nil else {
                panic(earlyFreeReason)
            }

            KernelLock.requireHeld()

            // Valid for the same reason.
            unsafe state?.heap.deallocate(pointer)
        }
    }

    /// How many pages `byteCount` bytes take.
    private static func pages(holding byteCount: Int) -> Int {
        let pageBytes = Int(PageGeometry.pageByteCount)
        return (byteCount + pageBytes - 1) / pageBytes
    }
}
