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
/// A tick preempts own code inside a job (``isPreemptible``): the thread gives the CPU away and comes
/// back to it, or, when its domain is being stopped, abandons the job the same way. Kernel code is
/// never preempted, so the kernel's hand-kept disciplines still hold.
///
/// Own code runs without the kernel lock, so the own code of several domains runs on several cores
/// at once: the thread gives the lock up as it enters own code and takes it back as it leaves, and
/// a kernel entry from own code takes it for the entry (``TypedDomain/asKernel(_:)``). Code that
/// abandons own code holds no lock then; it records why through the thread's record word, which
/// names a variable of the ``run(_:on:arena:holder:stack:)`` that runs the job.
///
/// - Context: Thread, but ``contain(_:)``, which is the fault path's, and ``isPreemptible``, which
///   the interrupt path reads.
enum OwnCode {
    /// A job to run as own code: two unowned words, which a frame may hold and be abandoned with.
    @safe private struct JobCall {
        /// The job.
        let job: UnownedJob

        /// The executor it runs on, its domain's.
        let executor: UnownedSerialExecutor
    }

    /// What ``run(_:on:arena:holder:stack:)`` runs as abandonable code: the job whose ``JobCall`` lies at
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
    private static let noRecordReason: StaticString = "a typed domain's job was abandoned with nowhere to say why"

    /// Whether the running thread runs a domain's own code.
    ///
    /// - Context: Any, a fault's included.
    static var isRunning: Bool {
        unsafe Machine.threadHeap != nil && Machine.kernelDepth == 0
    }

    /// Whether a tick may preempt the running thread: it runs a domain's own code inside a job, with
    /// a resume point to abandon it to.
    ///
    /// - Context: Any, the interrupt path's included: it reads no object.
    static var isPreemptible: Bool {
        isRunning && Machine.canAbandon
    }

    /// Who acts now: the domain whose own code runs, or else the kernel.
    static var actingHolder: SlotHolder {
        guard isRunning else {
            return .kernel
        }

        return .domain(UInt32(truncatingIfNeeded: Machine.threadHolder - holderOffset))
    }

    /// The holder word of a thread that runs `holder`'s own code, or nil for the kernel, which has
    /// none.
    static func holderWord(of holder: SlotHolder) -> UInt64? {
        guard case .domain(let number) = holder else {
            return nil
        }

        return UInt64(number) + holderOffset
    }

    /// Whether the running thread runs no task: its runtime words name none. True of every thread
    /// outside a job; false on a thread whose words another thread's job left behind.
    static var runningThreadSeesNoTask: Bool {
        unsafe withUnsafeCurrentTask { task in unsafe task == nil }
    }

    // MARK: - Running own code

    /// Runs `job` on `executor` as the own code of the domain that holds `arena` as `holder`, on
    /// `stack`, which a fault or a stop may end; returns how it ended the domain, or nil when the job
    /// ran to its next suspension.
    static func run(
        _ job: UnownedJob,
        on executor: DomainExecutor,
        arena: DomainArena,
        holder: SlotHolder,
        stack: borrowing ThreadStack
    ) -> DomainEnd? {
        var call = unsafe JobCall(job: job, executor: executor.asUnownedSerialExecutor())

        // How the job was abandoned: written through the thread's record word by the code that
        // abandons it, on this thread, and read here after.
        var ending: DomainEnd?
        enter(arena: arena, holder: holder)

        let abandoned = withUnsafeMutablePointer(to: &ending) { endingPointer in
            unsafe Machine.threadRecord = UnsafeMutableRawPointer(endingPointer)
            defer { unsafe Machine.threadRecord = nil }

            return withUnsafeMutablePointer(to: &call) { pointer in
                unsafe Machine.runAbandonable(runJob, argument: UnsafeMutableRawPointer(pointer), on: stack)
            }
        }

        leave()
        return abandoned ? ending : nil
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

        // The raised depth keeps a tick from preempting the record; the abandon puts it back.
        Machine.enterKernel()
        recordAbandon(.faultedInCode(.heapExhausted(byteCount: byteCount)))
        Machine.abandon()
    }

    // MARK: - Preemption

    /// Gives the CPU away from the own code a tick preempted, as kernel code, and comes back to it;
    /// or, when the domain is being stopped, abandons its job instead.
    ///
    /// Interrupts are unmasked only at the raised depth, where no tick preempts, as every thread runs
    /// with them unmasked. They are masked again before the depth comes down, so the code is not
    /// preempted again before it runs. The kernel lock is held from the raised depth until the
    /// depth is about to come down, or the job is abandoned.
    ///
    /// - Context: Thread, the preempted domain's, from `kernelPreempted`, with interrupts masked;
    ///   returns with them masked.
    static func yieldPreempted() {
        Machine.enterKernel()
        Machine.unmaskInterrupts()
        takeKernelLock()

        #if SELFTEST_EXCEPTION_MIGRATION
            ExceptionMigration.beforeYield()
        #endif

        Scheduler.yield()

        guard TypedDomain.isRunningDomainStopping else {
            Machine.maskInterrupts()
            giveKernelLockUp()
            Machine.leaveKernel()
            return
        }

        // The depth is still raised; the abandon puts it back.
        KernelLock.release()
        recordAbandon(.stopped)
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
    /// Both the thread's words and the CPU must say own code ran: the words that it was running, the
    /// vector that the exception came from `SP_EL0`. A fault in kernel code on `SP_EL1` stops the
    /// kernel even if the words were left wrong.
    ///
    /// - Context: Fault, with interrupts masked, and only when no other exception was being handled:
    ///   an interrupt's handler is never the domain's code, whatever thread it interrupted.
    static func contain(_ fault: Fault) {
        guard fault.isFromOwnCode, isRunning, Machine.canAbandon, let domainFault = DomainFault(fault) else {
            return
        }

        recordAbandon(.faultedInCode(domainFault))
        ExceptionContext.leave()
        Machine.abandon()
    }

    // MARK: - The kernel lock

    /// Gives the kernel lock up as the running thread goes on in own code, and records for the
    /// interrupt path whose code the core runs now (``InterruptPath/noteDomainCode(of:)``).
    ///
    /// - Context: Thread, holding the lock, with the thread's words naming the domain.
    static func giveKernelLockUp() {
        KernelLock.release()
        InterruptPath.noteDomainCode(of: Machine.threadHolder)
    }

    /// Takes the kernel lock back as the running thread leaves own code, and records that the core
    /// runs no domain's code now.
    ///
    /// - Context: Thread.
    static func takeKernelLock() {
        InterruptPath.noteKernelCode()
        KernelLock.acquire()
    }

    // MARK: - Private

    /// Sets the running thread's words for the domain that holds `arena` as `holder`, then gives the
    /// kernel lock up: from here the thread runs own code.
    private static func enter(arena: DomainArena, holder: SlotHolder) {
        guard unsafe Machine.threadHeap == nil else {
            panic(nestedReason)
        }

        guard let word = holderWord(of: holder) else {
            panic(kernelHolderReason)
        }

        Machine.threadHolder = word
        unsafe Machine.threadHeap = Unmanaged.passUnretained(arena).toOpaque()
        giveKernelLockUp()
    }

    /// Takes the kernel lock back, then clears what ``enter(arena:holder:)`` set.
    private static func leave() {
        takeKernelLock()
        unsafe Machine.threadHeap = nil
        Machine.threadHolder = noHolder
    }

    /// Calls `body` with the running domain's arena, reached through the thread's word with no
    /// retain, so that a frame abandoned meanwhile holds none.
    ///
    /// `body` runs as kernel code, as ``TypedDomain/asKernel(_:)`` runs it: on the thread's own stack,
    /// which the domain's code cannot have filled, and at a raised depth. The arena's lock, which
    /// kernel code on another core may wait for, is then never held by code a fault or a stop could
    /// abandon; a fault in the arena's code stops the kernel. No tick preempts the raised depth.
    ///
    /// - Precondition: own code runs.
    private static func withArena<Result>(_ body: (DomainArena) -> Result) -> Result {
        guard let heap = unsafe Machine.threadHeap else {
            panic(noArenaReason)
        }

        var result: Result?

        Machine.onKernelStack {
            Machine.enterKernel()
            defer { Machine.leaveKernel() }

            // Valid: the word holds the arena while own code runs, and the arena outlives the span,
            // as its domain holds it until after `leave()`.
            result = unsafe Unmanaged<DomainArena>.fromOpaque(heap)._withUnsafeGuaranteedRef(body)
        }

        guard let result else {
            panic(noArenaReason)
        }

        return result
    }

    /// Records why the running thread's job is about to be abandoned, in the variable of the
    /// ``run(_:on:arena:holder:stack:)`` that runs it.
    ///
    /// - Context: Thread or fault, on the job's thread, just before the abandon.
    private static func recordAbandon(_ end: DomainEnd) {
        guard let record = unsafe Machine.threadRecord else {
            panic(noRecordReason)
        }

        // Valid: the word names `run`'s variable while the job runs, and only this thread writes
        // it, which then abandons the job and so ends every access but `run`'s read after.
        unsafe record.assumingMemoryBound(to: DomainEnd?.self).pointee = end
    }
}
