import Drivers
import Storage
import Support
import Terminal

/// The disk beside the one the system was loaded from, and the store on it, if it holds one: the domains that
/// serve that store run until the system stops, for every service that has a right to a collection of it.
///
/// The kernel never makes a store there: the disk is the user's, and one that holds none is left as it is.
///
/// - Context: Boot thread, after `Scheduler.start()` and `KernelExecutor.start()`.
final class DataDisk {
    /// How the domains ended. It keeps nothing of them, so the machine can be measured once they are released.
    struct Shutdown {
        /// How many lives the storage domain had.
        let lifeCount: Int

        /// Whether the device is quiet and every page of both domains came back to its account.
        let isBalanced: Bool

        /// Says whether everything came back, comparing the machine with what it held in `before`, taken before
        /// any service was started. Called once every owner is released: the port's queue takes pages until then.
        func report(from before: KernelHoldings, writingTo serial: inout Drivers.Console) {
            let after = KernelHoldings.now
            let hasAll =
                isBalanced && after.bufferPagesInUse == before.bufferPagesInUse
                && after.openSlotCount == before.openSlotCount && after.threadStacksInUse == before.threadStacksInUse

            serial.writeDiagnostic("data disk closed after ")
            serial.write(decimal: lifeCount)
            serial.write(" lives of the storage domain, ")
            serial.write(hasAll ? "all pages returned\n" : "resources held\n")
        }
    }

    /// How long the boot waits at most for a disk that does not answer, and the end of the system for all that wait
    /// for one: many times what it takes to open a store of any size, of which at most 11 blocks are read.
    static let limitTicks = 3 * BootTicks.ticksPerSecond

    /// The store takes the whole disk.
    private static let firstBlock = 0

    /// The start of every line about one typed domain, as in the direct profile.
    private static let lineStart: StaticString = "domain "

    #if SITE_TEST
        /// Where the storage domain's first lives fault in the test build: one in the middle of a file of several
        /// mebibytes that a test reads again and again, and each of the next in its first commit, before the new
        /// revision is there, while it is on its way to the disk and once it is there.
        private static var faults: [StorageFault] {
            [
                .reading(count: 100), .committing(.beforeSuperblock, commit: 1),
                .committing(.superblockQueued, commit: 1), .committing(.beforeAnswer, commit: 1),
            ]
        }
    #else
        private static var faults: [StorageFault] { [] }
    #endif

    /// What is there, for the boot summary.
    let summary: BootInfo.DataDisk

    /// The rights to the store, which end before its domains are to.
    private let rights: [StoreRight]

    /// The domains that serve the store; nil when there is none.
    private let domains: StorageDomains?

    /// Whether the domains were stopped before their clients let them end.
    private var isAbandoned = false

    /// Whether there is a store that is served.
    var isServing: Bool { domains != nil }

    /// Whether a store may be there that a client must not take for a missing one: it is served, or it cannot be
    /// read now.
    var mayHoldStore: Bool {
        switch summary {
        case .store, .unusable, .timeout: true
        case .absent, .noStore: false
        }
    }

    private init(_ summary: BootInfo.DataDisk, serving rights: [StoreRight], through domains: StorageDomains? = nil) {
        self.summary = summary
        self.rights = rights
        self.domains = domains

        if domains == nil {
            for right in rights {
                right.end()
            }
        }
    }

    // MARK: - Starting

    /// Opens the store on `device` and serves `rights` from it, until ``stop(untilTick:writingTo:)``. Writes what both
    /// domains say meanwhile to `serial`. A machine without the disk has nothing to say.
    static func start(
        _ device: consuming VirtioDomainDevice?, serving rights: [StoreRight], writingTo serial: inout Drivers.Console
    ) -> DataDisk {
        guard let device else {
            return DataDisk(.absent, serving: rights)
        }

        guard let port = try? VirtioPort(opening: device) else {
            serial.writeDiagnostic("data disk setup failed\n")
            return DataDisk(.unusable, serving: rights)
        }

        let domains = StorageDomains(
            over: port, from: firstBlock, mayMakeStore: false, serving: rights, faultingAt: faults)
        let limit = InterruptPath.tickCount + limitTicks
        var hasEnded = false

        while domains.lives.finding == nil, !hasEnded, InterruptPath.tickCount < limit {
            hasEnded = drain(domains, into: &serial, untilTick: InterruptPath.tickCount + 1)
            domains.lives.updateFinding()
        }

        if case .store(let mebibytes)? = domains.lives.finding {
            // The domain said it in words before it sent the finding.
            _ = drain(domains, into: &serial, untilTick: InterruptPath.tickCount + 1)
            return DataDisk(.store(mebibytes: mebibytes), serving: rights, through: domains)
        }

        let summary: BootInfo.DataDisk

        switch domains.lives.finding {
        case .nothing?: summary = .noStore
        case nil where !hasEnded: summary = .timeout
        default: summary = .unusable
        }

        if case .timeout = summary {
            serial.writeDiagnostic("data disk timeout\n")
            domains.stop()
        }

        finish(domains, writingTo: &serial)
        return DataDisk(summary, serving: rights)
    }

    // MARK: - Stopping

    /// Writes what `domains` have to say to `serial` until all of it was said, or the tick `limit` has come. Returns
    /// whether they have ended.
    private static func drain(
        _ domains: StorageDomains, into serial: inout Drivers.Console, untilTick limit: UInt64
    ) -> Bool {
        ConsoleChannel.drain(
            domains.consoles + domains.lives.extraConsoles, into: &serial, lineStart: lineStart, untilTick: limit)
    }

    /// Waits until `domains`, with no client left or asked to stop, are over, and writes their last lines to
    /// `serial`. Stops them once they take too long.
    private static func finish(_ domains: StorageDomains, writingTo serial: inout Drivers.Console) {
        if !drain(domains, into: &serial, untilTick: InterruptPath.tickCount + limitTicks) {
            domains.stop()
            _ = drain(domains, into: &serial, untilTick: InterruptPath.tickCount + limitTicks)
        }

        domains.join()
    }

    /// Ends the store's domains at once, whatever their clients wait for, which then find the store closed, and says
    /// so on `serial`. For a disk that does not answer when the system ends.
    func abandon(writingTo serial: inout Drivers.Console) {
        guard let domains, !isAbandoned else {
            return
        }

        isAbandoned = true
        serial.writeDiagnostic("data disk timeout\n")
        domains.stop()
    }

    /// Lets the store's domains end, once nobody holds a right to it, and writes to `serial` what they still had to
    /// say. They end by themselves, and are stopped at the tick `limit`. Returns nil when there were none.
    func stop(untilTick limit: UInt64, writingTo serial: inout Drivers.Console) -> Shutdown? {
        guard let domains else {
            return nil
        }

        for right in rights {
            right.end()
        }

        if !isAbandoned, !Self.drain(domains, into: &serial, untilTick: limit) {
            abandon(writingTo: &serial)
        }

        Self.finish(domains, writingTo: &serial)
        return Shutdown(lifeCount: domains.supervisor.endedLifeCount, isBalanced: domains.gaveBack)
    }
}
