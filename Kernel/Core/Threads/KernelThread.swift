import Arch
import Support

/// One kernel thread: what it runs, the stack it runs on, and where it left off.
///
/// A class: the scheduler's queues hold it, and its identity is the thread's. Made by
/// ``Scheduler/spawn(_:_:)``, or by ``Scheduler/start()`` for the boot thread, which runs
/// `kernelMain` on the boot stack and so has neither a body nor a stack of its own, and for the
/// idle thread.
///
/// - Context: Thread.
final class KernelThread: Schedulable {
    private static let selfJoinReason: StaticString = "a thread cannot join itself"

    /// The thread's name, for whoever reads about it.
    let name: StaticString

    /// Where the thread left off when it is not on the CPU.
    let context: ThreadContext

    /// What the thread runs before it finishes; nil for the boot thread, and once the scheduler has
    /// taken it to run.
    var body: (() -> Void)?

    /// Where the thread is in its life. Only the scheduler's run queue changes it.
    var state = ThreadState.new

    /// The stack the thread runs on, until the scheduler takes it back after the thread finished;
    /// nil for the boot thread.
    var stack: ThreadStack?

    /// The threads blocked in ``join()`` until this one finishes, first to join first.
    var joiners: [KernelThread] = []

    /// The typed domain whose thread this is, while the domain lives; nil for every other thread.
    var domain: TypedDomain?

    init(name: StaticString, context: ThreadContext, stack: consuming ThreadStack?, body: (() -> Void)?) {
        self.name = name
        self.context = context
        self.stack = stack
        self.body = body
    }

    /// Blocks the running thread until this one has finished; returns at once if it has.
    ///
    /// - Context: Thread; panics in any other, when a thread joins itself, and in a task's code,
    ///   which must not block its thread.
    func join() {
        let joiner = Scheduler.current
        Scheduler.requireMaySwitch()

        guard state != .finished else {
            return
        }

        guard joiner !== self else {
            panic(Self.selfJoinReason)
        }

        joiners.append(joiner)
        Scheduler.block()
    }
}
