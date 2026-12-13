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
/// - **Memory.** On the domain's thread, code at kernel depth 0 is the domain's own, and its
///   allocations come from the arena; every kernel entry a domain reaches raises the depth
///   (``asKernel(_:)``), so what the kernel makes meanwhile comes from the kernel's heap. A block is
///   freed into the arena that holds it, by its address (``KernelHeap``).
/// - **Jobs.** Every job the runtime enqueues goes through ``KernelExecutor/enqueue(_:)``, which
///   gives a job whose memory lies in a domain's arena to that domain's queue. So a domain's tasks,
///   structured or not, and its actors' turns all run on its thread, and no domain code runs on the
///   kernel's executor.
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

    /// The depth of kernel code a domain's thread runs at when no domain code is running.
    private static let kernelDepth = 1

    private static let domainCodeNestedReason: StaticString = "a typed domain's code was entered from its own code"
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

    /// The depth of kernel code the domain's thread is in: zero while the domain's own code runs.
    private var depth = TypedDomain.kernelDepth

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

    /// The domain whose own code is running now, whose arena allocations come from; nil in kernel
    /// code, and before the scheduler starts.
    static var allocatingDomain: TypedDomain? {
        guard let domain = Scheduler.currentIfStarted?.domain, domain.depth == 0 else {
            return nil
        }

        return domain
    }

    /// Who acts in a capability's operation called now: the domain whose own code runs, or else the
    /// kernel.
    static var actingHolder: SlotHolder {
        allocatingDomain?.holder ?? .kernel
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
        thread = Scheduler.spawn(name) {
            self.ending = self.live {
                Task {
                    await Program.run(lent.grant)
                    TypedDomain.finishRoot()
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

    /// Runs `body` as kernel code: on a domain's thread, it raises the domain's depth for the call, so
    /// what `body` allocates comes from the kernel's heap. Elsewhere it only runs `body`.
    ///
    /// Every kernel entry a domain's code can reach goes through it: the capabilities' services, the
    /// job hook.
    static func asKernel<Result, Failure: Error>(_ body: () throws(Failure) -> Result) throws(Failure) -> Result {
        enterKernel()
        defer { leaveKernel() }
        return try body()
    }

    /// Raises the running domain's depth, as ``asKernel(_:)`` does around its body; for SwiftOS, which
    /// cannot pass its generic work through a closure of the kernel's.
    static func enterKernel() {
        Scheduler.currentIfStarted?.domain?.depth += 1
    }

    /// Lowers the depth ``enterKernel()`` raised.
    static func leaveKernel() {
        Scheduler.currentIfStarted?.domain?.depth -= 1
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
        Scheduler.current.domain?.isRootFinished = true
    }

    /// Makes the arena, starts the first task with `startRoot`, runs the domain's jobs until that
    /// task returns, and gives everything back.
    private func live(startingRootWith startRoot: () -> Void) -> DomainEnd {
        do {
            arena = try KernelHeap.makeArena(pageCount: Self.arenaPageCount)
        } catch {
            DomainRegistry.end(holder)
            return .notStarted(error)
        }

        DomainRegistry.add(self)
        Scheduler.current.domain = self

        runOwnCode(startRoot)
        serve()

        DomainRegistry.end(holder)
        Scheduler.current.domain = nil
        DomainRegistry.remove(self)
        endArena()
        return .finished
    }

    /// Runs the domain's jobs, oldest first, waiting when there is none, until its first task has
    /// returned; drops the jobs left then.
    private func serve() {
        while !isRootFinished {
            guard !jobs.isEmpty else {
                jobsArrived.wait()
                continue
            }

            let job = jobs.removeFirst()
            jobCount += 1
            runOwnCode { KernelExecutor.run(job, on: executor) }
        }

        hasStoppedServing = true
        droppedJobCount = jobs.count
        jobs.removeAll()
    }

    /// Runs `body` as the domain's own code, at depth zero.
    private func runOwnCode(_ body: () -> Void) {
        guard depth == Self.kernelDepth else {
            panic(Self.domainCodeNestedReason)
        }

        depth = 0
        body()
        depth = Self.kernelDepth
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
