import Support
import SwiftOS

/// Keeps one typed domain running: starts it, starts it again with the same grant when a fault ends
/// it, within a budget of restarts, and gives up past the budget; stops it for good when asked.
///
/// It watches from a kernel thread of its own, which joins the domain's lives one after another.
/// When it lets the domain go, a finished, stopped or given-up life, it dismisses it: the slots lent
/// to its lives close, and the domain's peers see them closed.
///
/// A class: the supervising thread and whoever asks for its report share one.
///
/// - Context: Thread.
final class Supervisor {
    /// The most restarts the budget allows within ``restartWindowTicks``.
    static let restartLimit = 3

    /// The ticks a restart counts against the budget for: a second.
    static let restartWindowTicks: UInt64 = 100

    /// The name of every supervising thread.
    private static let threadName: StaticString = "supervisor"

    /// The domain it supervises.
    let domain: TypedDomain

    /// How the lives that were followed by a restart ended, oldest first.
    private(set) var restartedAfter: [DomainEnd] = []

    /// How the last life ended, once the supervisor has let the domain go.
    private(set) var finalEnding: DomainEnd?

    /// Whether it gave up: a fault ended a life past the budget.
    private(set) var gaveUp = false

    /// The restarts it may still make.
    private var budget = RestartBudget(limit: Supervisor.restartLimit, windowTicks: Supervisor.restartWindowTicks)

    /// Whether it was asked to stop the domain, which it then never restarts.
    private var isStopping = false

    /// The supervising thread, from ``start(_:granting:)`` on.
    private var thread: KernelThread?

    /// A supervisor of `domain`, which is not started yet: capabilities can be minted for it first.
    init(_ domain: TypedDomain) {
        self.domain = domain
    }

    /// Starts the domain, lent `grant` for every life, and the thread that watches it.
    func start<Program: DomainProgram>(_ program: Program.Type, granting grant: consuming Program.Grant) {
        domain.startRestartable(program, granting: grant)
        thread = Scheduler.spawn(Self.threadName) { self.watch() }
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

            guard case .faultedInCode = ending, !isStopping else {
                finalEnding = ending
                break
            }

            guard budget.allowsRestart(atTick: InterruptPath.tickCount) else {
                finalEnding = ending
                gaveUp = true
                break
            }

            restartedAfter.append(ending)
            domain.restart()
        }

        domain.dismiss()
    }
}
