import Arch
import Support

/// The kernel's threads, and whose turn it is.
///
/// Cooperative: the kernel is not preemptible, so a thread keeps the CPU until it calls ``yield()``,
/// ``sleep(ticks:)`` or ``exit()``, waits on an ``Event`` or joins a thread. An interrupt borrows
/// the CPU and gives it back to the thread it interrupted; its handler touches no thread, and only
/// counts ticks, which the scheduler reads. The decisions are ``RunQueue``'s; this type applies
/// them with `Machine.switchContext`, gives each thread a stack, wakes sleepers whose tick has
/// come, and takes the stacks of finished threads back.
///
/// When nobody is ready, the idle thread runs: it waits for an interrupt, then looks again. A
/// sleeper is therefore woken at the first look after its tick, normally that tick's own interrupt;
/// a tick that lands between the idle thread's look and its wait is seen one tick late.
///
/// - Context: Thread; every entry point panics in any other.
enum Scheduler {
    private static let notStartedReason: StaticString = "the scheduler is used before it started"
    private static let startedTwiceReason: StaticString = "the scheduler was started twice"
    private static let exceptionContextReason: StaticString = "the scheduler is used in exception context"
    private static let finishedThreadResumedReason: StaticString = "a finished thread was resumed"
    private static let taskSwitchesReason: StaticString = "a task cannot block or switch its thread"
    private static let ownCodeSwitchesReason: StaticString = "a domain's own code cannot block or switch its thread"

    /// The run queue; nil until ``start()``.
    ///
    /// The third variable the compiler cannot see is safe, exempted by hand. Its discipline:
    ///
    /// - only thread context touches it, which each entry point's first step makes a checked fact;
    /// - there is one CPU, and the kernel's code is not preempted: only a typed domain's own code is,
    ///   which never touches the queue, so thread context never overlaps itself;
    /// - no access spans a switch: each takes the queue's decision and ends, and only then does the
    ///   CPU move to another thread, which starts its own accesses afresh.
    ///
    /// Each use says which part makes it valid.
    nonisolated(unsafe) private static var queue: RunQueue<KernelThread>? = nil

    /// The thread running now.
    static var current: KernelThread {
        requireThreadContext()

        // Valid by the discipline on `queue`: a read in thread context.
        guard let running = unsafe queue?.running else {
            panic(notStartedReason)
        }

        return running
    }

    /// The thread running now, or nil before ``start()``: for the allocation hooks, which run before
    /// the scheduler too. Unlike ``current``, it does not check the context; its callers have.
    static var currentIfStarted: KernelThread? {
        // Valid by the discipline on `queue`: a read, in thread context by the caller's check.
        unsafe queue?.running
    }

    /// Makes the running code the boot thread, and makes the idle thread, which runs when nobody is
    /// ready.
    ///
    /// - Context: Thread, once, after `KernelHeap.start(with:)` and with interrupts unmasked, which
    ///   every thread then finds them.
    static func start() {
        requireThreadContext()

        // Valid by the discipline on `queue`: its one write from nil, in thread context.
        guard unsafe queue == nil else {
            panic(startedTwiceReason)
        }

        let boot = KernelThread(name: "boot", context: Machine.adoptBootContext(), stack: nil, body: nil)
        unsafe queue = RunQueue(running: boot)

        let idleStack: ThreadStack

        do {
            idleStack = try KernelHeap.makeThreadStack()
        } catch {
            panic(error.reason)
        }

        // Valid by the discipline on `queue`: thread context, and no switch until the call ends.
        unsafe queue?.adoptIdle(makeThread("idle", runIdle, on: idleStack))
    }

    /// A new thread that runs `body`, then finishes. It waits for its turn behind every thread that
    /// is ready now.
    ///
    /// Panics when no stack can be made for it.
    @discardableResult
    static func spawn(_ name: StaticString, _ body: @escaping () -> Void) -> KernelThread {
        do {
            return try spawnIfStackFree(name, body)
        } catch {
            panic(error.reason)
        }
    }

    /// A new thread that runs `body`, as ``spawn(_:_:)`` makes one, for a caller that can do
    /// without: a domain's start, which then ends not started.
    ///
    /// - Throws: what ``KernelHeap/makeThreadStack()`` throws, when no stack can be made for
    ///   it. Nothing is made then.
    static func spawnIfStackFree(_ name: StaticString, _ body: @escaping () -> Void) throws(MemoryError)
        -> KernelThread
    {
        requireStarted()

        let thread = makeThread(name, body, on: try KernelHeap.makeThreadStack())
        makeReady(thread)
        return thread
    }

    /// Gives the CPU to the next ready thread, if any, and returns when this thread's turn comes
    /// again. With no other thread ready it returns at once.
    ///
    /// Panics in a task's code, as ``requireMaySwitch()`` says: a task gives way with `await`.
    static func yield() {
        requireStarted()
        requireMaySwitch()
        switchAway(leaving: .staysReady)
    }

    /// Puts the running thread to sleep for `ticks` ticks of the timer at least, and returns once
    /// they have passed and its turn has come. Zero ticks is a ``yield()``.
    ///
    /// Panics in a task's code, even for zero ticks: a task sleeps with `KernelClock`, which
    /// suspends only the task.
    static func sleep(ticks: UInt64) {
        requireStarted()
        requireMaySwitch()

        guard ticks > 0 else {
            switchAway(leaving: .staysReady)
            return
        }

        let (dueTick, overflowed) = InterruptPath.tickCount.addingReportingOverflow(ticks)
        switchAway(leaving: .sleeps(untilTick: overflowed ? UInt64.max : dueTick))
    }

    /// Blocks the running thread until another makes it ready with ``makeReady(_:)``. For
    /// ``Event`` and ``KernelThread/join()``, which first record who waits for what.
    ///
    /// Panics in a task's code, as ``requireMaySwitch()`` says.
    static func block() {
        requireStarted()
        requireMaySwitch()
        switchAway(leaving: .waits)
    }

    /// Puts `thread`, new or blocked, at the end of the line.
    static func makeReady(_ thread: KernelThread) {
        requireStarted()

        // Valid by the discipline on `queue`: thread context, and no switch until the call ends.
        unsafe queue?.makeReady(thread)
    }

    /// Panics unless this is thread context.
    static func requireThreadContext() {
        guard !ExceptionContext.isActive else {
            panic(exceptionContextReason)
        }
    }

    /// Panics in a task's code, and in a typed domain's own code. A job runs on the executor's thread
    /// and must return on it: blocking that thread would stop every task, the one that would wake it
    /// included, and switching away mid-job would leave the job's flag up while other threads run.
    /// Tasks wait and give way with `await`. Own code switches only when a tick preempts it, through
    /// ``OwnCode/yieldPreempted()``, at the kernel's depth; a switch at own code's depth would carry
    /// the domain's thread words, and its stack, into kernel code that expects neither. Every entry
    /// point that switches checks it before it changes anything; ``Event`` and
    /// ``KernelThread/join()`` check it first, even when they would not block.
    static func requireMaySwitch() {
        guard !KernelExecutor.isRunningJob else {
            panic(taskSwitchesReason)
        }

        guard !OwnCode.isRunning else {
            panic(ownCodeSwitchesReason)
        }
    }

    // MARK: - Switching

    /// Records the running thread's `departure`, wakes the sleepers whose tick has come, threads and
    /// tasks, then applies the run queue's choice: switches to the thread the queue names, if it names one, and
    /// on return, which is this thread's next turn, takes back what finished meanwhile.
    ///
    /// Only the two contexts cross the switch; the references to the threads end before it, so a
    /// thread that finishes here leaves none behind on its stack.
    private static func switchAway(leaving departure: RunQueue<KernelThread>.Departure) {
        let from = current.context
        let tick = InterruptPath.tickCount

        // Valid by the discipline on `queue`: each access ends with its statement, before the switch.
        unsafe queue?.depart(departure)
        unsafe queue?.wakeSleepers(atTick: tick)

        // A woken task enqueues a job, which makes the executor's thread ready, even when it is the
        // thread departing to wait for jobs: it then goes on, and finds the job.
        KernelClock.wakeDue(atTick: tick)

        guard let to = unsafe queue?.takeNext()?.context else {
            return
        }

        Machine.switchContext(from: from, to: to)
        reclaimFinished()
    }

    /// What a new thread runs first, on its own stack: takes back what finished before its first
    /// turn, runs its body, and ends it.
    private static func runCurrentThread() -> Never {
        reclaimFinished()
        runBody()
        exit()
    }

    /// Ends the running thread, after making ready every thread that joined it. The next thread
    /// that runs takes its stack back.
    ///
    /// Private: a thread ends by returning from its body. Called from inside one, it would never
    /// return to the body's frames, so their releases and `defer`s would never run.
    private static func exit() -> Never {
        requireStarted()
        requireMaySwitch()
        wakeJoiners()
        switchAway(leaving: .finishes)
        panic(finishedThreadResumedReason)
    }

    /// What the idle thread runs: gives way to anyone ready, and with nobody ready waits for the
    /// next interrupt, which may make a sleeper due.
    private static func runIdle() {
        while true {
            switchAway(leaving: .staysReady)
            Machine.waitForInterrupt()
        }
    }

    /// A new thread that runs `body` on a stack of its own, not yet handed to the run queue.
    private static func makeThread(
        _ name: StaticString, _ body: @escaping () -> Void, on stack: consuming ThreadStack
    ) -> KernelThread {
        let context = Machine.makeContext(on: stack) { Scheduler.runCurrentThread() }
        return KernelThread(name: name, context: context, stack: stack, body: body)
    }

    /// Makes ready every thread that joined the running one. A call of its own, so its references
    /// end before the running thread's last switch.
    private static func wakeJoiners() {
        let finishing = current
        let joiners = finishing.joiners
        finishing.joiners = []

        for joiner in joiners {
            makeReady(joiner)
        }
    }

    /// Runs the running thread's body, once, taking it out of the thread first. A call of its own,
    /// so the references it takes end when the body returns, before ``exit()``: what the body
    /// captured goes then, even while someone keeps the thread's handle.
    private static func runBody() {
        let running = current
        let body = running.body
        running.body = nil
        body?()
    }

    /// Gives the stacks of the threads that finished back to the kernel heap's memory. None of them
    /// is running: the queue hands a thread over only after it left the CPU.
    private static func reclaimFinished() {
        // Valid by the discipline on `queue`: thread context, and no switch until the call ends.
        guard let finished = unsafe queue?.takeFinished() else {
            return
        }

        for thread in finished {
            if let stack = thread.stack.take() {
                KernelHeap.returnThreadStack(stack)
            }
        }
    }

    // MARK: - Checks

    /// Panics unless this is thread context and the scheduler has started.
    private static func requireStarted() {
        requireThreadContext()

        // Valid by the discipline on `queue`: a read in thread context, which the check above made
        // sure of.
        guard unsafe queue != nil else {
            panic(notStartedReason)
        }
    }
}
