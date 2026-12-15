import Arch
import Support
import SwiftOS
import _Concurrency

/// A typed domain: a Swift module the compiler checked, running in the kernel's address space with
/// a thread, a heap and capabilities of its own.
///
/// The domain's code runs only on its thread, as the jobs of its tasks. Its objects, tasks and
/// actors live in its arena, from the moment its first task is made, so they never mix with the
/// kernel's or another domain's:
///
/// - **Memory.** On the domain's thread, its own code (``OwnCode``) allocates from the arena; every
///   kernel entry a domain reaches raises the thread's depth (``asKernel(_:)``), so what the kernel
///   makes meanwhile comes from the kernel's heap. A block is freed into the arena that holds it, by
///   its address (``KernelHeap``).
/// - **Jobs.** Every job the runtime enqueues goes through ``KernelExecutor/enqueue(_:)``, which
///   gives a job whose memory lies in a domain's arena to that domain's queue. So a domain's tasks,
///   structured or not, and its actors' turns all run on its thread, and no domain code runs on the
///   kernel's executor.
/// - **Faults.** A job runs as code a fault can abandon. A failed run-time check, an overflow of the
///   thread's stack or a full arena in the domain's own code ends the domain alone, with
///   ``DomainEnd/faultedInCode(_:)``; its thread goes on in the kernel and ends it as below.
/// - **Preemption and stop.** A tick preempts the domain's own code (``OwnCode``), so a domain that
///   never awaits keeps nobody from the CPU. ``stop()`` ends it between jobs, at a preemption, or in
///   a console write it waits in.
///
/// The domain has finished when its first task returns. Its waiting tasks are then dropped from
/// every channel, its capabilities close, and only then do its arena and its thread go back: once
/// they have, no kernel record points into the arena.
///
/// A supervisor may start it again with the same grant (``startRestartable(_:granting:)``,
/// ``restart()``): it keeps its holder, and the slots it was first started with are lent to every
/// life, closed only by ``dismiss()``. What a life gained itself closes at that life's end.
///
/// A class: the domain's thread, whoever joins it, the allocation hooks and the registry share one.
///
/// - Context: Thread.
final class TypedDomain {
    private static let unendedReason: StaticString = "a joined typed domain has no ending"
    private static let noOutcomeReason: StaticString = "kernel code a typed domain called returned nothing"
    private static let notRestartableReason: StaticString = "a typed domain was restarted that cannot be"
    private static let stillLivingReason: StaticString = "a typed domain was restarted or dismissed while it lives"
    private static let startedReason: StaticString = "a typed domain was ended unstarted after it started"

    /// The domain's name, for its thread and its lines.
    let name: StaticString

    /// The domain as a holder of slots: its capabilities' slots are held under this.
    let holder = DomainRegistry.newHolder()

    /// The domain's executor, which its jobs run on.
    private let executor = DomainExecutor()

    /// Signalled when a job is enqueued for the domain.
    private let jobsArrived = Event()

    /// How many page frames each life's arena gets: what its program asks for, once it is started.
    private var arenaPageCount = 0

    /// The domain's heap; nil before the domain's thread makes it and after it ends.
    private(set) var arena: DomainArena?

    /// The jobs enqueued for the domain and not yet run, oldest first.
    private var jobs: [UnownedJob] = []

    /// Whether the domain's first task has returned.
    private var isRootFinished = false

    /// Whether the domain's thread has stopped running its jobs.
    private var hasStoppedServing = false

    /// The domain's thread, from ``start(_:granting:)`` on: its current life's.
    private var thread: KernelThread?

    /// How the domain's current life ended, once it has.
    private var ending: DomainEnd?

    /// What starts the first task of a life, lent the grant; nil once the grant has gone.
    private var startRoot: (() -> Void)?

    /// The kernel's record of the grant, a ``LentGrant``, kept while a life may borrow it.
    private var lent: AnyObject?

    /// The slots lent to every life, when the domain may be restarted; nil when its end closes all.
    private var lentSlots: [SlotID]?

    /// Whether the domain is to stop: its thread ends it at the next point it looks. Never cleared.
    private(set) var isStopRequested = false

    /// The console channel a write of the domain's waits in for room, if one does.
    private var writingTo: ConsoleChannel?

    /// The most bytes the domain held in its arena at once, headers included.
    private(set) var peakArenaBytes = 0

    /// How many bytes the domain still held in its arena when it ended.
    private(set) var arenaBytesAtEnd = 0

    /// How many jobs ran on the domain's thread.
    private(set) var jobCount = 0

    /// How many jobs were still queued when the domain finished, and were dropped.
    private(set) var droppedJobCount = 0

    /// How many jobs reached the domain after it stopped running them: a task woken that should have
    /// been forgotten. Refused, and counted.
    private(set) var lateJobCount = 0

    /// Who acts in a capability's operation called now: the domain whose own code runs, or else the
    /// kernel.
    static var actingHolder: SlotHolder {
        OwnCode.actingHolder
    }

    /// Whether the domain whose thread runs is to stop.
    static var isRunningDomainStopping: Bool {
        Scheduler.current.domain?.isStopRequested ?? false
    }

    /// A domain named `name`, not yet started: capabilities can be minted for it.
    init(name: StaticString) {
        self.name = name
    }

    // MARK: - Starting and joining

    /// Starts the domain on a thread of its own: makes its arena, and runs `Program.run` as its first
    /// task, lent `grant`. Its end closes every slot it holds, and the grant goes.
    func start<Program: DomainProgram>(_ program: Program.Type, granting grant: consuming Program.Grant) {
        keep(grant, for: Program.self)
        live()
    }

    /// Starts the domain as ``start(_:granting:)`` does, so that it can be started again: the slots it
    /// holds now, its grant's, stay open across its ends until ``dismiss()``.
    func startRestartable<Program: DomainProgram>(_ program: Program.Type, granting grant: consuming Program.Grant) {
        lentSlots = DomainRegistry.slots(heldBy: holder)
        keep(grant, for: Program.self)
        live()
    }

    /// Starts a new life of a restartable domain whose last life has ended and been joined: a new
    /// thread and arena, the same holder, lent the same grant.
    func restart() {
        guard lentSlots != nil else {
            panic(Self.notRestartableReason)
        }

        guard ending != nil else {
            panic(Self.stillLivingReason)
        }

        ending = nil
        isRootFinished = false
        hasStoppedServing = false
        live()
    }

    /// Ends a domain that was never started, for `reason`: closes the slots minted for it, and its
    /// ending, which ``join()`` returns at once, says it did not start.
    func endUnstarted(for reason: StaticString) {
        guard thread == nil, ending == nil, startRoot == nil else {
            panic(Self.startedReason)
        }

        DomainRegistry.end(holder)
        ending = .notStarted(reason: reason)
    }

    /// Ends a restartable domain for good, once its last life has ended and been joined: closes the
    /// slots lent to its lives, and lets the grant go.
    func dismiss() {
        guard ending != nil else {
            panic(Self.stillLivingReason)
        }

        DomainRegistry.end(holder)
        letGrantGo()
    }

    /// Asks the domain to stop: between its jobs, at its next preemption, which comes within a tick
    /// while its own code runs, or at once from a console write waiting for room. It then ends
    /// ``DomainEnd/stopped``. Nothing happens to a domain that has ended.
    ///
    /// A stop is for good: a life started after it stops before its first job, so a stop that comes
    /// between a life's end and a restart is not lost.
    func stop() {
        isStopRequested = true
        jobsArrived.signal()
        writingTo?.interruptWriter()
    }

    /// Blocks until the domain has ended, and says how.
    func join() -> DomainEnd {
        thread?.join()

        guard let ending else {
            panic(Self.unendedReason)
        }

        return ending
    }

    // MARK: - Kernel entries

    /// Runs `body` as kernel code: on the thread's own stack, not the stack the domain's own code
    /// runs on, and at a raised depth, so on a domain's thread what `body` allocates comes from the
    /// kernel's heap, and a fault in it stops the kernel.
    ///
    /// Every kernel entry a domain's code can reach goes through it: the capabilities' services, the
    /// job hook, the free of a kernel block. The stack comes first: however deep the domain's code
    /// went, the kernel's frames are on a stack it cannot have filled, and a fault before the depth
    /// is raised is still the domain's own.
    ///
    /// Entered from own code, it takes the kernel lock for `body` and gives it up after; entered from
    /// kernel code, which holds the lock already, it leaves the lock alone. The lock is taken only
    /// once the depth is raised: a tick that preempted the waiting thread at depth 0 would have it
    /// take the lock again to yield.
    static func asKernel<Result, Failure: Error>(_ body: () throws(Failure) -> Result) throws(Failure) -> Result {
        var outcome: Swift.Result<Result, Failure>?
        let fromOwnCode = OwnCode.isRunning

        Machine.onKernelStack {
            Machine.enterKernel()

            if fromOwnCode {
                OwnCode.takeKernelLock()
            }

            defer {
                if fromOwnCode {
                    OwnCode.giveKernelLockUp()
                }

                Machine.leaveKernel()
            }

            outcome = Swift.Result { () throws(Failure) -> Result in try body() }
        }

        guard let outcome else {
            panic(Self.noOutcomeReason)
        }

        return try outcome.get()
    }

    /// Writes `bytes` to `channel` for the domain whose thread runs, giving up when it is to stop
    /// while it waits for room.
    static func write(_ bytes: Span<UInt8>, to channel: ConsoleChannel) {
        let domain = Scheduler.current.domain
        domain?.writingTo = channel
        _ = channel.write(bytes) { domain?.isStopRequested ?? false }
        domain?.writingTo = nil
    }

    /// Puts `job` at the end of the domain's queue and wakes its thread.
    ///
    /// - Precondition: called by ``KernelExecutor/enqueue(_:)``, as kernel code.
    func enqueue(_ job: UnownedJob) {
        guard !hasStoppedServing else {
            lateJobCount += 1
            return
        }

        jobs.append(job)
        jobsArrived.signal()
    }

    // MARK: - The domain's life, on its thread

    /// Records that the running domain's first task has returned: the domain has finished.
    private static func finishRoot() {
        asKernel { Scheduler.current.domain?.isRootFinished = true }
    }

    /// Keeps `grant` for the domain's lives, and what starts `Program` lent it.
    private func keep<Program: DomainProgram>(_ grant: consuming Program.Grant, for program: Program.Type) {
        let kept = LentGrant(grant)
        let lease = kept.lease
        lent = kept
        arenaPageCount = Program.heapPageCount

        // The task, in the arena, holds the lease and no reference: `lent` keeps the grant for every life.
        startRoot = {
            Task {
                await lease.borrow { grant in await Program.run(grant) }
                TypedDomain.finishRoot()
            }
        }
    }

    /// Starts a life on a new thread; ends it not started when no stack is free for the thread.
    private func live() {
        do {
            thread = try Scheduler.spawnIfStackFree(name) {
                self.end(as: self.liveOnThread())
            }
        } catch {
            thread = nil
            DomainRegistry.end(holder, sparing: lentSlots ?? [])
            end(as: .notStarted(reason: error.reason))
        }
    }

    /// Ends this life as `ending`, and lets the grant go unless a restart may borrow it.
    private func end(as ending: DomainEnd) {
        self.ending = ending

        if lentSlots == nil {
            letGrantGo()
        }
    }

    /// Lets the grant go: no life may borrow it again.
    private func letGrantGo() {
        startRoot = nil
        lent = nil
        lentSlots = nil
    }

    /// Makes the arena, starts the first task, runs the domain's jobs until that task returns, a
    /// fault or a stop ends one, or a stop comes between them, and gives back everything but the lent
    /// slots.
    private func liveOnThread() -> DomainEnd {
        // The domain's own code runs on a stack of its own, for this life.
        let ownStack: ThreadStack

        do {
            ownStack = try KernelHeap.makeThreadStack()
        } catch {
            DomainRegistry.end(holder, sparing: lentSlots ?? [])
            return .notStarted(reason: error.reason)
        }

        let made: DomainArena

        do {
            made = try KernelHeap.makeArena(pageCount: arenaPageCount)
        } catch {
            KernelHeap.returnThreadStack(ownStack)
            DomainRegistry.end(holder, sparing: lentSlots ?? [])
            return .notStarted(reason: error.reason)
        }

        arena = made
        DomainRegistry.add(self)
        Scheduler.current.domain = self

        if let startRoot {
            OwnCode.runUnabandonable(arena: made, holder: holder, startRoot)
        }

        let lifeEnd = serve(in: made, on: ownStack)
        KernelHeap.returnThreadStack(ownStack)

        DomainRegistry.end(holder, sparing: lentSlots ?? [])
        Scheduler.current.domain = nil
        DomainRegistry.remove(self)
        endArena()
        return lifeEnd
    }

    /// Runs the domain's jobs, oldest first, waiting when there is none, until its first task has
    /// returned, a job was abandoned, or a stop was asked for; drops the jobs left then, and returns
    /// how the life ended.
    private func serve(in arena: DomainArena, on ownStack: borrowing ThreadStack) -> DomainEnd {
        var abandoned: DomainEnd?

        while abandoned == nil, !isRootFinished, !isStopRequested {
            guard !jobs.isEmpty else {
                jobsArrived.wait()
                continue
            }

            let job = jobs.removeFirst()
            jobCount += 1
            DomainRegistry.countJob()
            abandoned = OwnCode.run(job, on: executor, arena: arena, holder: holder, stack: ownStack)
        }

        hasStoppedServing = true
        droppedJobCount = jobs.count
        jobs.removeAll()
        return abandoned ?? (isRootFinished ? .finished : .stopped)
    }

    /// Records what the arena held, and gives its frames back.
    private func endArena() {
        guard let ended = arena else {
            return
        }

        arena = nil
        peakArenaBytes = ended.peakBytesInUse
        arenaBytesAtEnd = ended.bytesInUse
        KernelHeap.endArena(ended)
    }
}
