import ProgramLibrary
import Programs
import Support
import someOS

/// The programs installed on the data disk, for as long as the system runs: the programs domain, with the one right
/// to read their collection of the store. ``DataDisk`` runs the domains that serve it.
///
/// The domain is started once. After a fault in it there are no installed programs until the next boot. A fault of
/// the storage domain only makes it wait for the next life.
///
/// - Context: Boot thread, after `Scheduler.start()` and `KernelExecutor.start()`.
final class InstalledPrograms {
    /// Where a session asks for programs.
    let source: ProgramSource

    private let programs = TypedDomain(name: Programs.name)

    /// The pages of the images on their way to a box.
    private let account = PageAccount(pageLimit: Programs.allowancePages)

    /// Starts the programs domain, which reads the store through `right`, one that ``makeRight()`` made.
    init(reading right: SupervisedStoreRight) {
        let requests = DomainServices.makeChannel(
            of: ProgramRequest.self, capacity: ProgramSource.requestCapacity, senderHeldBy: .kernel,
            receiverHeldBy: programs.holder)

        source = ProgramSource(requests.first)
        programs.start(
            Programs.self,
            granting: ProgramsGrant(
                storage: right.hand(to: programs.holder),
                allowance: DomainServices.mintAllowance(over: account, heldBy: programs.holder),
                requests: requests.second))
    }

    /// The right to read the programs' collection, for the owner of the store to serve. It writes nothing.
    static func makeRight() -> SupervisedStoreRight {
        SupervisedStoreRight(to: ProgramManifest.collection, canWrite: false, keepsHistory: false)
    }

    /// Closes the source, and lets the domain end once it answered what was asked. One that waits for a disk that
    /// does not answer until the tick `limit` ends once `closeStorage` has closed its store.
    func stop(untilTick limit: UInt64, closingStorageWith closeStorage: () -> Void) {
        source.close()

        while !programs.hasEnded, InterruptPath.tickCount < limit {
            Scheduler.sleep(ticks: 1)
        }

        if !programs.hasEnded {
            closeStorage()
            programs.stop()
        }

        _ = programs.join()
    }
}
