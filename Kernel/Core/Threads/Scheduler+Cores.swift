import Arch
import Support

extension Scheduler {
    /// The name of a started core's first thread.
    private static let coreThreadName: StaticString = "core"

    /// The first thread of every core started so far, by core number, kept for good: the core runs
    /// on the thread's stack, which must never go back to the heap. Each becomes its core's idle
    /// thread when the core joins the scheduler (``joinThisCore()``).
    ///
    /// Exempt by hand, as `queue` is: only thread context touches it, under the kernel lock, in
    /// single accesses that call out to nothing that comes back here.
    nonisolated(unsafe) private static var coreThreads = PerCore<KernelThread?>(repeating: nil)

    private static let noCoreThreadReason: StaticString = "a core joined the scheduler with no thread made for it"

    /// Makes the thread `core`, about to start, runs first, on a thread stack of its own, and
    /// returns its context, which `Machine.startCore(affinity:on:)` starts the core in.
    ///
    /// The thread is on no queue yet: the core enters it from its start, with interrupts masked,
    /// and it calls `entry`, which must never return, and which joins the core to the scheduler.
    ///
    /// Panics when no stack can be made for it.
    ///
    /// - Context: Thread, on the boot core.
    static func makeCoreThread(for core: CoreIndex, running entry: @convention(c) () -> Void) -> ThreadContext {
        requireThreadContext()
        KernelLock.requireHeld()

        let stack: ThreadStack

        do {
            stack = try KernelHeap.makeThreadStack()
        } catch {
            panic(error.reason)
        }

        let context = Machine.makeContext(on: stack, entry: entry)

        let thread = KernelThread(name: coreThreadName, context: context, stack: stack, body: nil)

        // Valid by the discipline on `coreThreads`: thread context, one access.
        unsafe coreThreads[core.rawValue] = thread
        return context
    }

    /// Joins the calling core to the scheduler, whose thread becomes its idle thread, and runs
    /// that: from here the core takes whichever thread is ready, and waits for interrupts when
    /// nobody is.
    ///
    /// - Context: Thread, the core's first, holding the kernel lock, with interrupts unmasked.
    static func joinThisCore() -> Never {
        requireStarted()
        KernelLock.requireHeld()

        let core = Machine.coreIndex

        // Valid by the discipline on `coreThreads`: thread context under the lock, one access.
        guard let thread = unsafe coreThreads[core.rawValue] else {
            panic(noCoreThreadReason)
        }

        adoptIdle(thread, runningOn: core)
        runIdle()
        preconditionFailure("an idle thread never stops")
    }
}
