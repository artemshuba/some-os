import Block
import Disk
import Drivers
import Scribe
import Support
import someOS

/// The boot's proof that a disk can be driven by a typed domain and served to another over a typed
/// protocol: the disk domain drives the virtio block device, and the scribe reads and writes
/// through it with ``BlockRequest``s, its buffer moving to the device and back, never copied.
///
/// The disk domain reads the disk's size from the device's configuration, checks that it reads the
/// device's answers, and serves the scribe until the scribe lets its sender go. After both end, the
/// device is reset and every page is back. The host checks the disk's image after the boot.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum DiskDemonstration {
    /// The start of every line about one typed domain, as ``TypedDomainDemonstration``'s.
    private static let lineStart = TypedDomainDemonstration.lineStart

    /// How many requests the disk's channel holds.
    private static let requestCapacity = 4

    #if SELFTEST_DISK_DEPARTURES
        /// The departures a kernel built to test the disk's client has the disk take after the boot's
        /// own round, each in a round of its own: around the scribe's write, its second request,
        /// before the disk receives it, after, and after its device wrote it.
        private static let departures: [DiskDeparture] = [
            .beforeReceiving(request: 2), .afterReceiving(request: 2), .afterServing(request: 2),
        ]
    #endif

    /// Runs the disk domain over `device` and the scribe as its client, writes their lines and
    /// their endings; then runs ``StorageDemonstration`` over the same device. Returns whether the
    /// device is quiet and every page of theirs came back. A kernel built with
    /// `SELFTEST_DISK_DEPARTURES` runs a round for each of ``departures`` between the two.
    ///
    /// One built with `SELFTEST_STORAGE_LIMITS` runs ``StorageLimitsDemonstration`` in place of all these, one
    /// built with `SELFTEST_STORAGE_SPACE` runs ``StorageSpaceDemonstration``, one built with
    /// `SELFTEST_LARGE_VALUES` runs ``LargeValuesDemonstration``, and one built with `SELFTEST_STORAGE_REPLAY` runs
    /// ``StorageReplayDemonstration``.
    static func run(over device: consuming VirtioDomainDevice, writingTo console: inout Drivers.Console) -> Bool {
        let port = VirtioPort(device)

        #if SELFTEST_STORAGE_LIMITS
            return StorageLimitsDemonstration.run(over: port, writingTo: &console)
        #elseif SELFTEST_STORAGE_SPACE
            return StorageSpaceDemonstration.run(over: port, writingTo: &console)
        #elseif SELFTEST_LARGE_VALUES
            return LargeValuesDemonstration.run(over: port, writingTo: &console)
        #elseif SELFTEST_STORAGE_REPLAY
            return StorageReplayDemonstration.run(over: port, writingTo: &console)
        #else
            return runRounds(over: port, writingTo: &console)
        #endif
    }

    /// Runs the scribe's rounds over `port`, then ``StorageDemonstration``.
    private static func runRounds(over port: VirtioPort, writingTo console: inout Drivers.Console) -> Bool {
        let servedGaveBack = runRound(over: port, departure: nil, writingTo: &console)

        #if SELFTEST_DISK_DEPARTURES
            let departuresGaveBack = runDepartures(over: port, writingTo: &console)
        #else
            let departuresGaveBack = true
        #endif

        let storageGaveBack = StorageDemonstration.run(over: port, writingTo: &console)
        return servedGaveBack && departuresGaveBack && storageGaveBack
    }

    /// Runs one round over `port`: the disk, leaving as `departure` says, and the scribe; returns
    /// whether the device is quiet and every page of theirs came back.
    private static func runRound(
        over port: VirtioPort,
        departure: DiskDeparture?,
        writingTo console: inout Drivers.Console
    ) -> Bool {
        let disk = TypedDomain(name: Disk.name)
        let scribe = TypedDomain(name: Scribe.name)
        let diskChannel = ConsoleChannel(name: Disk.name)
        let scribeChannel = ConsoleChannel(name: Scribe.name, sharingReadinessWith: diskChannel)
        let diskAccount = PageAccount(pageLimit: Disk.allowancePages)
        let scribeAccount = PageAccount(pageLimit: Scribe.allowancePages)

        // The disk's requests: the scribe sends, the disk receives.
        let requests = DomainServices.makeChannel(
            of: BlockRequest.self, capacity: requestCapacity, senderHeldBy: scribe.holder,
            receiverHeldBy: disk.holder)

        disk.start(
            Disk.self,
            granting: DiskGrant(
                console: DomainServices.mintConsole(writingTo: diskChannel, heldBy: disk.holder),
                device: DomainServices.mintVirtio(over: port, heldBy: disk.holder),
                allowance: DomainServices.mintAllowance(over: diskAccount, heldBy: disk.holder),
                requests: requests.second,
                departure: departure))
        scribe.start(
            Scribe.self,
            granting: ScribeGrant(
                console: DomainServices.mintConsole(writingTo: scribeChannel, heldBy: scribe.holder),
                disk: requests.first,
                allowance: DomainServices.mintAllowance(over: scribeAccount, heldBy: scribe.holder)))

        // One reader for both: each waits for the other.
        ConsoleChannel.drain([diskChannel, scribeChannel], into: &console, lineStart: lineStart)
        TypedDomainDemonstration.writeEnding(of: scribe, to: &console)
        TypedDomainDemonstration.writeEnding(of: disk, to: &console)
        return port.isQuiet && diskAccount.pagesInUse == 0 && scribeAccount.pagesInUse == 0
    }

    #if SELFTEST_DISK_DEPARTURES
        /// Runs a round over `port` for each of ``departures``, and after each says whether the
        /// scribe ended, the device is quiet and every page came back; returns whether they did in
        /// every round.
        private static func runDepartures(over port: VirtioPort, writingTo console: inout Drivers.Console) -> Bool {
            var everyGaveBack = true

            for departure in departures {
                let gaveBack = runRound(over: port, departure: departure, writingTo: &console)
                everyGaveBack = everyGaveBack && gaveBack

                console.writeDiagnostic("disk: left ")
                writeMoment(of: departure, to: &console)
                console.write(
                    gaveBack
                        ? "; its client ended, and its device and every page came back\n"
                        : "; its device stayed busy, or a page did not come back\n")
            }

            return everyGaveBack
        }

        /// Writes when the disk left: before receiving request N, or with it received or served.
        private static func writeMoment(of departure: DiskDeparture, to console: inout Drivers.Console) {
            switch departure {
            case .beforeReceiving(let request):
                console.write("before receiving request ")
                console.write(decimal: request)
            case .afterReceiving(let request):
                console.write("with request ")
                console.write(decimal: request)
                console.write(" received")
            case .afterServing(let request):
                console.write("with request ")
                console.write(decimal: request)
                console.write(" served")
            }
        }
    #endif
}
