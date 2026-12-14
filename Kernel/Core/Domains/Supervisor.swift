import Arch
import Support
import SwiftOS

/// Keeps one typed domain running: starts it, starts it again when a fault ends it, within a budget
/// of restarts, and gives up past the budget; stops it for good when asked.
///
/// A life after a fault starts in one of two ways, chosen when the domain is first started:
///
/// - **On the same grant** (``start(_:granting:)``): the same domain, holder and lent slots. When
///   the supervisor lets the domain go, a finished, stopped or given-up life, it dismisses it: the
///   slots lent to its lives close, and the domain's peers see them closed.
/// - **On a fresh grant** (``start(_:grantingEachLife:)``), for a driver: each life is a domain of
///   its own, whose end closes every slot it held, so its device is reset and its buffers come back
///   before the next life's grant is made (invariant 25).
///
/// It watches from a kernel thread of its own, which joins the domain's lives one after another.
///
/// A class: the supervising thread and whoever asks for its report share one.
///
/// - Context: Thread.
final class Supervisor {
    /// The most restarts the budget allows within ``restartWindowTicks``.
    static let restartLimit = 3

    /// The ticks a restart counts against the budget for: a second.
    static let restartWindowTicks: UInt64 = 100

    /// How many lives' endings it keeps, the last ones: every life of a domain that used up its
    /// budget at once, and no more, so that a domain that faults now and then for ever, always within
    /// its budget, does not grow the kernel's heap.
    static let keptEndingCount = restartLimit + 1

    /// The name of every supervising thread.
    private static let threadName: StaticString = "supervisor"

    /// The domain it supervises: the current life's, when each life is a domain of its own.
    private(set) var domain: TypedDomain

    /// How many of the domain's lives have ended.
    private(set) var endedLifeCount = 0

    /// How the last ``keptEndingCount`` lives ended, oldest first; the last is the final one once the
    /// supervisor has let the domain go.
    private(set) var recentEndings: [DomainEnd] = []

    /// Whether it gave up: a fault ended a life past the budget.
    private(set) var gaveUp = false

    /// What the supervising thread does once it let the domain go, after the last life's end: what
    /// the kernel keeps for the domain's lives, a channel that gives each to a peer, can close then.
    /// Set before the start.
    var whenLetGo: (() -> Void)?

    /// The restarts it may still make.
    private var budget = RestartBudget(limit: Supervisor.restartLimit, windowTicks: Supervisor.restartWindowTicks)

    /// Whether it was asked to stop the domain, which it then never restarts.
    private var isStopping = false

    /// The supervising thread, from the start on.
    private var thread: KernelThread?

    /// Starts a life on a fresh grant made for the domain it is given; nil when every life is lent
    /// the first grant.
    private var startOnFreshGrant: ((TypedDomain) -> Void)?

    /// A supervisor of `domain`, which is not started yet: capabilities can be minted for it first.
    init(_ domain: TypedDomain) {
        self.domain = domain
    }

    /// Starts the thread that watches the domain, and then the domain, lent `grant` for every life.
    /// With no stack free for the thread, the domain never starts: its slots close, the grant goes,
    /// and its one ending says why.
    ///
    /// The thread first: it runs only once this caller gives way, by when the domain has started.
    func start<Program: DomainProgram>(_ program: Program.Type, granting grant: consuming Program.Grant) {
        do {
            thread = try Scheduler.spawnIfStackFree(Self.threadName) { self.watch() }
        } catch {
            domain.endUnstarted(for: error.reason)
            record(domain.join())
            whenLetGo?()
            return
        }

        domain.startRestartable(program, granting: grant)
    }

    /// Starts the thread that watches the domain, and then the domain, on a grant `makeGrant` makes
    /// for it. After a fault, the next life is a new domain of the same name, on a new grant
    /// `makeGrant` makes once every slot of the last life has closed. With no stack free for the
    /// thread, the domain never starts and no grant is made.
    func start<Program: DomainProgram>(
        _ program: Program.Type,
        grantingEachLife makeGrant: @escaping (TypedDomain) -> Program.Grant
    ) {
        let startOnFreshGrant: (TypedDomain) -> Void = { domain in
            domain.start(program, granting: makeGrant(domain))
        }

        self.startOnFreshGrant = startOnFreshGrant

        do {
            thread = try Scheduler.spawnIfStackFree(Self.threadName) { self.watch() }
        } catch {
            domain.endUnstarted(for: error.reason)
            record(domain.join())
            whenLetGo?()
            return
        }

        startOnFreshGrant(domain)
    }

    /// Stops the domain for good: its life ends ``DomainEnd/stopped``, and no other starts.
    func stop() {
        isStopping = true
        domain.stop()
    }

    /// Blocks until the supervisor has let the domain go.
    func join() {
        thread?.join()
    }

    /// Joins each life; restarts the domain after a fault while the budget allows, and dismisses it
    /// otherwise.
    private func watch() {
        while true {
            let ending = domain.join()
            record(ending)

            guard case .faultedInCode = ending, !isStopping else {
                break
            }

            guard budget.allowsRestart(atTick: InterruptPath.tickCount) else {
                gaveUp = true
                break
            }

            startNextLife()
        }

        // A life on a fresh grant closed its slots at its end; there is nothing lent to dismiss.
        if startOnFreshGrant == nil {
            domain.dismiss()
        }

        whenLetGo?()
    }

    /// Starts the life after a fault: on the same grant, or as a new domain on a fresh one.
    private func startNextLife() {
        guard let startOnFreshGrant else {
            domain.restart()
            return
        }

        let next = TypedDomain(name: domain.name)
        domain = next

        // A stop asked since the check in `watch` reached the last life; this one stops before its
        // first job.
        if isStopping {
            next.stop()
        }

        startOnFreshGrant(next)
    }

    /// Counts a life that ended as `ending`, and keeps its ending in place of the oldest kept.
    private func record(_ ending: DomainEnd) {
        endedLifeCount += 1

        if recentEndings.count == Self.keptEndingCount {
            recentEndings.removeFirst()
        }

        recentEndings.append(ending)
    }
}
