import Arch
import Support
import _Concurrency

/// A typed domain's own code on its thread, and what the kernel does while it runs, without
/// touching an object.
///
/// The thread runs own code while its heap word names the domain's arena (``Machine/threadHeap``)
/// and its depth is 0 (``Machine/kernelDepth``): the words are the thread's own, set for the span
/// and cleared after, and every kernel entry raises the depth. A job runs as code a fault can abandon
/// (``Machine/runAbandonable(_:argument:)``): a contained fault, or a full arena, discards every
/// frame above the resume point and the domain's thread goes on in the kernel, which ends the
/// domain.
///
/// Those frames are never returned from, so nothing they hold is ever released. So the way in
/// holds no counted reference: a job is passed as two unowned words, and the allocation hook reaches
/// the arena through the thread's word, unretained. Allocation routing and the acting holder read
/// only the words, so a fault anywhere in own code abandons nothing counted.
///
/// - Context: Thread, but ``contain(_:)``, which is the fault path's.
enum OwnCode {
    /// A job to run as own code: two unowned words, which a frame may hold and be abandoned with.
    @safe private struct JobCall {
        /// The job.
        let job: UnownedJob

        /// The executor it runs on, its domain's.
        let executor: UnownedSerialExecutor
    }

    /// What ``run(_:on:arena:holder:)`` runs as abandonable code: the job whose ``JobCall`` lies at
    /// `pointer`. A C function of one pointer, so its caller hands it nothing counted.
    private static let runJob: @convention(c) (UnsafeMutableRawPointer?) -> Void = { pointer in
        // Valid: the pointer is to a `JobCall` on the caller's stack, below the resume point, which
        // lives until this returns or is abandoned.
        guard let call = unsafe pointer?.load(as: JobCall.self) else {
            return
        }

        unsafe call.job.runSynchronously(on: call.executor)
    }

    /// The value of the holder word for a holder that is not a domain: never stored, as only domains
    /// run own code.
    private static let noHolder: UInt64 = 0

    /// One more than a domain's number in the holder word, so that a zeroed word names nobody.
    private static let holderOffset: UInt64 = 1

    private static let arenaFullReason: StaticString = "a typed domain's arena is full where it cannot stop"
    private static let nestedReason: StaticString = "a typed domain's code was entered from its own code"
    private static let kernelHolderReason: StaticString = "the kernel was asked to run as a domain"
    private static let noArenaReason: StaticString = "a typed domain's arena was asked for outside its code"

    /// The fault that ended the running domain's own code: written just before the thread abandons
    /// it, by the fault path or the allocation hook, and read by the same thread just after, in
    /// ``run(_:on:arena:holder:)``.
    ///
    /// Exempt by hand: one CPU, and nothing else runs between the write and the read, the fault path
    /// with interrupts masked and the hook with no switch.
    nonisolated(unsafe) private static var lastFault: DomainFault?

    /// Whether the running thread runs a domain's own code.
    ///
    /// - Context: Any, a fault's included.
    static var isRunning: Bool {
        unsafe Machine.threadHeap != nil && Machine.kernelDepth == 0
    }

    /// Who acts now: the domain whose own code runs, or else the kernel.
    static var actingHolder: SlotHolder {
        guard isRunning else {
            return .kernel
        }

        return .domain(UInt32(truncatingIfNeeded: Machine.threadHolder - holderOffset))
    }

    /// Whether the running thread runs no task: its runtime words name none. True of every thread
    /// outside a job; false on a thread whose words another thread's job left behind.
    static var runningThreadSeesNoTask: Bool {
        unsafe withUnsafeCurrentTask { task in unsafe task == nil }
    }

    // MARK: - Running own code

    /// Runs `job` on `executor` as the own code of the domain that holds `arena` as `holder`, a fault
    /// in which ends only the job; returns that fault, or nil when the job ran to its next
    /// suspension.
    static func run(
        _ job: UnownedJob,
        on executor: DomainExecutor,
        arena: DomainArena,
        holder: SlotHolder
    ) -> DomainFault? {
        var call = unsafe JobCall(job: job, executor: executor.asUnownedSerialExecutor())
        enter(arena: arena, holder: holder)

        let abandoned = withUnsafeMutablePointer(to: &call) { pointer in
            unsafe Machine.runAbandonable(runJob, argument: UnsafeMutableRawPointer(pointer))
        }

        leave()
        return abandoned ? takeLastFault() : nil
    }

    /// Runs `body`, kernel code that makes the domain's objects, as the own code of the domain that
    /// holds `arena` as `holder`: what it allocates comes from the arena. Nothing can abandon it, so
    /// a fault in it stops the kernel.
    static func runUnabandonable(arena: DomainArena, holder: SlotHolder, _ body: () -> Void) {
        enter(arena: arena, holder: holder)
        body()
        leave()
    }

    // MARK: - Memory

    /// A payload of `byteCount` bytes at a multiple of `alignment`, from the running domain's arena.
    /// When the arena is full, ends the domain's job (``DomainFault/heapExhausted(byteCount:)``), or
    /// panics where nothing can be abandoned.
    ///
    /// - Precondition: ``isRunning``.
    static func allocate(byteCount: Int, alignment: Int) -> UnsafeMutableRawPointer {
        let pointer = unsafe withArena { arena in unsafe arena.allocate(byteCount: byteCount, alignment: alignment) }

        if let pointer = unsafe pointer {
            return unsafe pointer
        }

        guard Machine.canAbandon else {
            panic(arenaFullReason)
        }

        // Valid by the discipline on `lastFault`: thread context, and no switch before the read.
        unsafe lastFault = .heapExhausted(byteCount: byteCount)
        Machine.abandon()
    }

    /// Frees `pointer` into the running domain's arena when own code runs and the arena holds it;
    /// returns whether it did.
    static func deallocate(_ pointer: UnsafeMutableRawPointer) -> Bool {
        guard isRunning else {
            return false
        }

        return withArena { arena in
            guard arena.addresses.contains(UInt(bitPattern: pointer)) else {
                return false
            }

            unsafe arena.deallocate(pointer)
            return true
        }
    }

    // MARK: - Faults

    /// Ends the running domain's job for `fault`, when the domain's own code took it and the kernel
    /// can contain it: the domain's thread goes on at its resume point. Returns otherwise, and the
    /// caller stops the kernel.
    ///
    /// - Context: Fault, with interrupts masked, and only when no other exception was being handled:
    ///   an interrupt's handler is never the domain's code, whatever thread it interrupted.
    static func contain(_ fault: Fault) {
        guard isRunning, Machine.canAbandon, let domainFault = DomainFault(fault) else {
            return
        }

        // Valid by the discipline on `lastFault`: interrupts stay masked until the thread reads it.
        unsafe lastFault = domainFault
        ExceptionContext.leave()
        Machine.abandon()
    }

    // MARK: - Private

    /// Sets the running thread's words for the domain that holds `arena` as `holder`.
    private static func enter(arena: DomainArena, holder: SlotHolder) {
        guard unsafe Machine.threadHeap == nil else {
            panic(nestedReason)
        }

        guard case .domain(let number) = holder else {
            panic(kernelHolderReason)
        }

        Machine.threadHolder = UInt64(number) + holderOffset
        unsafe Machine.threadHeap = Unmanaged.passUnretained(arena).toOpaque()
    }

    /// Clears what ``enter(arena:holder:)`` set.
    private static func leave() {
        unsafe Machine.threadHeap = nil
        Machine.threadHolder = noHolder
    }

    /// Calls `body` with the running domain's arena, reached through the thread's word with no
    /// retain, so that a frame abandoned meanwhile holds none.
    ///
    /// - Precondition: own code runs.
    private static func withArena<Result>(_ body: (DomainArena) -> Result) -> Result {
        guard let heap = unsafe Machine.threadHeap else {
            panic(noArenaReason)
        }

        // Valid: the word holds the arena while own code runs, and the arena outlives the span, as
        // its domain holds it until after `leave()`.
        return unsafe Unmanaged<DomainArena>.fromOpaque(heap)._withUnsafeGuaranteedRef(body)
    }

    /// Takes the fault the running thread's own code was abandoned for.
    private static func takeLastFault() -> DomainFault? {
        // Valid by the discipline on `lastFault`: the same thread wrote it just before the abandon.
        defer { unsafe lastFault = nil }
        return unsafe lastFault
    }
}
