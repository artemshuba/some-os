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
///
/// The domain has finished when its first task returns. Its waiting tasks are then dropped from
/// every channel, its capabilities close, and only then do its arena and its thread go back: once
/// they have, no kernel record points into the arena.
///
/// A class: the domain's thread, whoever joins it, the allocation hooks and the registry share one.
///
/// - Context: Thread.
final class TypedDomain {
    /// How many page frames a domain's arena gets: 256 KiB, as a box's budget.
    private static let arenaPageCount = 64

    private static let unendedReason: StaticString = "a joined typed domain has no ending"

    /// The domain's name, for its thread and its lines.
    let name: StaticString

    /// The domain as a holder of slots: its capabilities' slots are held under this.
    let holder = DomainRegistry.newHolder()

    /// The domain's executor, which its jobs run on.
    private let executor = DomainExecutor()

    /// Signalled when a job is enqueued for the domain.
    private let jobsArrived = Event()

    /// The domain's heap; nil before the domain's thread makes it and after it ends.
    private(set) var arena: DomainArena?

    /// The jobs enqueued for the domain and not yet run, oldest first.
    private var jobs: [UnownedJob] = []

    /// Whether the domain's first task has returned.
    private var isRootFinished = false

    /// Whether the domain's thread has stopped running its jobs.
    private var hasStoppedServing = false

    /// The domain's thread, from ``start(_:granting:)`` on.
    private var thread: KernelThread?

    /// How the domain ended, once it has.
    private var ending: DomainEnd?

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

    /// A domain named `name`, not yet started: capabilities can be minted for it.
    init(name: StaticString) {
        self.name = name
    }

    // MARK: - Starting and joining

    /// Starts the domain on a thread of its own: makes its arena, and runs `Program.run` as its first
    /// task, lent `grant`.
    func start<Program: DomainProgram>(_ program: Program.Type, granting grant: consuming Program.Grant) {
        DomainServices.install()

        let lent = LentGrant(grant)
        let lease = lent.lease

        thread = Scheduler.spawn(name) {
            // The task, in the arena, holds the grant's lease and no reference: the kernel keeps the
            // grant, `lent`, until the domain has ended.
            withExtendedLifetime(lent) {
                self.ending = self.live {
                    Task {
                        await lease.borrow { grant in await Program.run(grant) }
                        TypedDomain.finishRoot()
                    }
                }
            }
        }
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

    /// Runs `body` as kernel code: it raises the running thread's depth for the call, so on a
    /// domain's thread what `body` allocates comes from the kernel's heap, and a fault in it stops the
    /// kernel.
    ///
    /// Every kernel entry a domain's code can reach goes through it: the capabilities' services, the
    /// job hook, the free of a kernel block.
    static func asKernel<Result, Failure: Error>(_ body: () throws(Failure) -> Result) throws(Failure) -> Result {
        enterKernel()
        defer { leaveKernel() }
        return try body()
    }

    /// Raises the running domain's depth, as ``asKernel(_:)`` does around its body; for SwiftOS, which
    /// cannot pass its generic work through a closure of the kernel's.
    static func enterKernel() {
        Machine.enterKernel()
    }

    /// Lowers the depth ``enterKernel()`` raised.
    static func leaveKernel() {
        Machine.leaveKernel()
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

    /// Makes the arena, starts the first task with `startRoot`, runs the domain's jobs until that
    /// task returns or a fault ends one, and gives everything back.
    private func live(startingRootWith startRoot: () -> Void) -> DomainEnd {
        let made: DomainArena

        do {
            made = try KernelHeap.makeArena(pageCount: Self.arenaPageCount)
        } catch {
            DomainRegistry.end(holder)
            return .notStarted(error)
        }

        arena = made
        DomainRegistry.add(self)
        Scheduler.current.domain = self

        OwnCode.runUnabandonable(arena: made, holder: holder, startRoot)
        let fault = serve(in: made)

        DomainRegistry.end(holder)
        Scheduler.current.domain = nil
        DomainRegistry.remove(self)
        endArena()
        return fault.map { .faultedInCode($0) } ?? .finished
    }

    /// Runs the domain's jobs, oldest first, waiting when there is none, until its first task has
    /// returned or a fault has ended a job; drops the jobs left then, and returns that fault.
    private func serve(in arena: DomainArena) -> DomainFault? {
        var fault: DomainFault?

        while !isRootFinished, fault == nil {
            guard !jobs.isEmpty else {
                jobsArrived.wait()
                continue
            }

            let job = jobs.removeFirst()
            jobCount += 1
            fault = OwnCode.run(job, on: executor, arena: arena, holder: holder)
        }

        hasStoppedServing = true
        droppedJobCount = jobs.count
        jobs.removeAll()
        return fault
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
