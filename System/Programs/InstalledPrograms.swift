import Drivers
import ProgramLibrary
import Programs
import Storage
import Support
import someOS

/// The programs installed on the data disk, for as long as the system runs: the disk and storage domains over the
/// disk, and the programs domain with the only right to the store, which may read one collection.
///
/// The three end in turn once the source of programs is closed. The programs domain lets its right go, the storage
/// domain then has no client, and the disk domain nobody that asks it.
///
/// The programs domain is started once. After a fault in it there are no installed programs until the next boot.
///
/// - Context: Boot thread, after `Scheduler.start()` and `KernelExecutor.start()`.
final class InstalledPrograms {
    /// How the domains ended. It keeps nothing of them, so the machine can be measured once they are released.
    struct Shutdown {
        /// Whether the device is quiet and every page of the three domains came back to its account.
        let isBalanced: Bool

        /// Says whether everything came back, comparing the machine with what it held in `before`, taken before
        /// anything was started. Called after the last reference to the ``InstalledPrograms`` is gone: the port's
        /// queue takes pages until then.
        func report(from before: KernelHoldings, writingTo serial: inout Drivers.Console) {
            let after = KernelHoldings.now
            let hasAll =
                isBalanced && after.bufferPagesInUse == before.bufferPagesInUse
                && after.openSlotCount == before.openSlotCount && after.threadStacksInUse == before.threadStacksInUse

            serial.writeDiagnostic(
                hasAll ? "data disk stopped, all pages returned\n" : "data disk stopped, resources held\n")
        }
    }

    /// The store takes the whole disk.
    private static let firstBlock = 0

    /// The start of every line about one typed domain, as in the direct profile.
    private static let lineStart: StaticString = "domain "

    /// Where a session asks for programs.
    let source: ProgramSource

    private let domains: StorageDomains
    private let programs = TypedDomain(name: Programs.name)

    /// The pages of the images on their way to a box.
    private let account = PageAccount(pageLimit: Programs.allowancePages)

    /// Starts the three domains over `port`. The kernel never makes a store there: the disk is the user's.
    init(over port: VirtioPort) {
        let right = StoreRight(
            to: ProgramManifest.collection, canWrite: false, keepsHistory: false, heldBy: programs.holder)
        let requests = DomainServices.makeChannel(
            of: ProgramRequest.self, capacity: ProgramSource.requestCapacity, senderHeldBy: .kernel,
            receiverHeldBy: programs.holder)

        source = ProgramSource(requests.first)
        domains = StorageDomains(over: port, from: Self.firstBlock, mayMakeStore: false, serving: [right])
        programs.start(
            Programs.self,
            granting: ProgramsGrant(
                stores: right.takeGranted(),
                allowance: DomainServices.mintAllowance(over: account, heldBy: programs.holder),
                requests: requests.second))
    }

    /// Waits until the storage domain says what is on the disk, but not past the tick `limit`, and writes what the
    /// domains say meanwhile to `serial`. Returns nil when it said nothing.
    func waitForFinding(untilTick limit: UInt64, writingTo serial: inout Drivers.Console) -> StorageFinding? {
        while InterruptPath.tickCount < limit {
            let finding = domains.lives.currentFinding

            // Looks once more after the finding: the line about it is in the channel by then.
            let hasEnded = ConsoleChannel.drain(
                domains.consoles, into: &serial, lineStart: Self.lineStart, untilTick: InterruptPath.tickCount + 1)

            if finding != nil || hasEnded {
                return finding ?? domains.lives.currentFinding
            }
        }

        return nil
    }

    /// Ends the domains, which give back what they held. They end by themselves, and are stopped when that takes
    /// more than `ticks`: the disk may not answer.
    @discardableResult
    func stop(within ticks: UInt64, writingTo serial: inout Drivers.Console) -> Shutdown {
        source.close()

        let hasEnded = ConsoleChannel.drain(
            domains.consoles, into: &serial, lineStart: Self.lineStart, untilTick: InterruptPath.tickCount + ticks)

        if !hasEnded {
            programs.stop()
            domains.stop()
            serial.writeDiagnostic("data disk timeout\n")
            ConsoleChannel.drain(domains.consoles, into: &serial, lineStart: Self.lineStart)
        }

        _ = programs.join()
        domains.join()

        for channel in domains.lives.extraConsoles {
            channel.drain(into: &serial, lineStart: Self.lineStart)
        }

        return Shutdown(isBalanced: domains.gaveBack && account.pagesInUse == 0)
    }
}
