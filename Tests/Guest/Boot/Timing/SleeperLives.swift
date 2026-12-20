import Sleeper
import Support
import someOS

/// Sleeper with its clock and its channels, for the boot's demonstration and for the sweeps of stops.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
struct SleeperLives {
    private static let refusedReason: StaticString = "the kernel could not tell sleeper what its lives do"

    /// The domain, for its user to start with ``grant(faults:)``.
    let domain = TypedDomain(name: Sleeper.name)

    /// What it writes.
    let channel = ConsoleChannel(name: Sleeper.name)

    /// The clock every life waits on.
    let clock = DomainClock.overSystemCounter()

    /// The grant of lives that do what `faults` says, in turn, the last of them finishing with a right
    /// to the clock of its own.
    func grant(faults: [Bool]) -> SleeperGrant {
        let plans = DomainServices.makeChannel(
            of: Bool.self, capacity: faults.count, senderHeldBy: .kernel, receiverHeldBy: domain.holder)
        let clocks = DomainServices.makeChannel(
            of: MonotonicClock.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: domain.holder)

        // The kernel's senders close when this returns; what they sent stays queued.
        for fault in faults {
            guard plans.first.sendWithoutWaiting(fault) else {
                panic(Self.refusedReason)
            }
        }

        guard clocks.first.sendWithoutWaiting(DomainServices.mintClock(over: clock, heldBy: .kernel)) else {
            panic(Self.refusedReason)
        }

        return SleeperGrant(
            console: DomainServices.mintConsole(writingTo: channel, heldBy: domain.holder),
            clock: DomainServices.mintClock(over: clock, heldBy: domain.holder),
            ownClocks: clocks.second, faults: plans.second)
    }
}
