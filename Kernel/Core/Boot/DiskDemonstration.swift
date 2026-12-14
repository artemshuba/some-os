import Block
import Disk
import Drivers
import Scribe
import Support
import SwiftOS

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

    /// Runs the disk domain over `device` and the scribe as its client, writes their lines and
    /// their endings; returns whether the device is quiet and every page of theirs came back.
    static func run(over device: consuming VirtioDomainDevice, writingTo console: inout Drivers.Console) -> Bool {
        let port = VirtioPort(device)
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
                requests: requests.second))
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

        let quiet = port.isQuiet
        _ = consume port
        return quiet && diskAccount.pagesInUse == 0 && scribeAccount.pagesInUse == 0
    }
}
