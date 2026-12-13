import _Concurrency

/// Swift concurrency's global executor: one kernel thread that runs the jobs the runtime enqueues,
/// oldest first.
///
/// The runtime hands every job that has no executor of its own, a task's first one, a task resumed
/// after a suspension, an actor's turn, to ``kernelEnqueueJob(_:)``, which puts it at the end of the
/// queue and signals the executor thread's event. The executor thread runs at most ``jobsPerTurn``
/// jobs, then yields, so the scheduler's turn comes, and sleepers, threads and tasks, wake even while
/// the queue stays full; with the queue empty it waits on the event. So the scheduler is the
/// executor's idle state, and no job runs in an interrupt.
///
/// A job runs on ``shared``: the runtime's generic executor has no Swift spelling, and a job that
/// starts on this one hops to an actor's executor as it would from there.
///
/// A class only to be a `SerialExecutor`; it has no state of its own, and everything else is static.
///
/// - Context: Thread; every operation panics in any other.
final class KernelExecutor: SerialExecutor {
    /// The executor every job runs on.
    static let shared = KernelExecutor()

    /// How many jobs the executor thread runs before it yields: enough that a switch is rare next to
    /// a job, few enough that the scheduler's turn comes within a short batch.
    private static let jobsPerTurn = 16

    /// The jobs enqueued and not yet run, oldest first.
    ///
    /// Exempt by hand: thread context only, like `queue` in `Scheduler`.
    nonisolated(unsafe) private static var jobs: [UnownedJob] = []

    /// Whether the executor thread is running a job. Exempt by hand, as ``jobs`` is. One flag for
    /// the CPU is right because a job never switches its thread: ``Scheduler`` refuses.
    nonisolated(unsafe) private static var runningJob = false

    /// Signalled after each job is enqueued; the executor thread waits on it with the queue empty.
    ///
    /// Exempt by hand, as ``jobs`` is.
    nonisolated(unsafe) private static let jobsArrived = Event()

    /// Whether the executor thread is running a job: a task's code, which must not block or switch
    /// its thread.
    static var isRunningJob: Bool {
        // Valid by the discipline on `runningJob`: a read in thread context.
        unsafe runningJob
    }

    /// Starts the executor thread.
    ///
    /// - Context: Thread, once, after `Scheduler.start()`. Jobs enqueued before wait for it.
    static func start() {
        Scheduler.spawn("executor") { serve() }
    }

    /// Puts `job` at the end of the queue of the typed domain whose arena holds it, or else at the end
    /// of this executor's, and wakes the thread that runs it. A kernel entry for a domain's code,
    /// which reaches it whenever a task is made or resumed (``TypedDomain/asKernel(_:)``).
    static func enqueue(_ job: UnownedJob) {
        Scheduler.requireThreadContext()

        TypedDomain.asKernel {
            // A job is a pointer to the task or the actor it runs, which lives in its maker's heap.
            if let domain = DomainRegistry.owner(ofAddress: unsafe unsafeBitCast(job, to: UInt.self)) {
                domain.enqueue(job)
                return
            }

            // Valid by the discipline on `jobs`: thread context, and no switch until the call ends.
            unsafe jobs.append(job)
            unsafe jobsArrived.signal()
        }
    }

    /// Runs `job` to its next suspension on `executor`: a typed domain's, on the domain's thread.
    static func run(_ job: UnownedJob, on executor: DomainExecutor) {
        unsafe job.runSynchronously(on: executor.asUnownedSerialExecutor())
    }

    /// Takes a job the runtime gives this executor directly, as it gives the global one.
    func enqueue(_ job: consuming ExecutorJob) {
        Self.enqueue(UnownedJob(job))
    }

    /// What the executor thread runs: a batch of jobs, then a yield; with no job, a wait.
    private static func serve() {
        while true {
            // Valid by the discipline on `jobs`: a read in thread context.
            guard unsafe !jobs.isEmpty else {
                unsafe jobsArrived.wait()
                continue
            }

            runBatch()
            Scheduler.yield()
        }
    }

    /// Runs up to ``jobsPerTurn`` jobs, oldest first.
    private static func runBatch() {
        var ran = 0

        // Valid by the discipline on `jobs` and `runningJob`: thread context, and a job never
        // switches its thread, which `Scheduler.requireMaySwitch()` enforces.
        while ran < jobsPerTurn, let job = unsafe jobs.first {
            unsafe jobs.removeFirst()
            unsafe runningJob = true
            unsafe job.runSynchronously(on: shared.asUnownedSerialExecutor())
            unsafe runningJob = false
            ran += 1
        }
    }
}

/// The runtime's global executor hook: every job with no executor of its own comes here.
///
/// `ExecutorImpl.h` declares it `SWIFT_CC(swift)`, which `@_silgen_name` gives and `@c` would not:
/// same symbol, not the same contract.
///
/// - Context: Thread; panics in any other.
@_silgen_name("swift_task_enqueueGlobalImpl") @inline(never)
public func kernelEnqueueJob(_ job: UnownedJob) {
    KernelExecutor.enqueue(job)
}
