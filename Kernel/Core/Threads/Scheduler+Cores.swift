import Arch
import Support

extension Scheduler {
    /// The name of a started core's first thread.
    private static let coreThreadName: StaticString = "core"

    /// The first thread of every core started so far, kept for good: the core runs on the thread's
    /// stack, which must never go back to the heap. The scheduler never runs these threads; their
    /// cores do, from their start.
    ///
    /// Exempt by hand, as `queue` is: only thread context touches it, on the boot core, in single
    /// accesses that call out to nothing that comes back here, and no other core runs kernel
    /// thread code yet.
    nonisolated(unsafe) private static var coreThreads: [KernelThread] = []

    /// Makes the thread a core about to start runs first, on a thread stack of its own, and returns
    /// its context, which `Machine.startCore(affinity:on:)` starts the core in.
    ///
    /// The thread is on no queue: the core enters it from its start, with interrupts masked, and
    /// it calls `entry`, which must never return.
    ///
    /// Panics when no stack can be made for it.
    ///
    /// - Context: Thread, on the boot core.
    static func makeCoreThread(running entry: @convention(c) () -> Void) -> ThreadContext {
        requireThreadContext()

        let stack: ThreadStack

        do {
            stack = try KernelHeap.makeThreadStack()
        } catch {
            panic(error.reason)
        }

        let context = Machine.makeContext(on: stack, entry: entry)

        // Valid by the discipline on `coreThreads`: thread context, one access.
        unsafe coreThreads.append(KernelThread(name: coreThreadName, context: context, stack: stack, body: nil))
        return context
    }
}
