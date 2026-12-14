import Checker
import Drivers
import Filler
import Support
import SwiftOS

/// The boot's proof that page buffers move between typed domains without being copied, are paid
/// from an allowance, and come back however a domain ends.
///
/// The kernel gives the filler and the checker an allowance each and the channels between them, and
/// the filler one more channel, to give its buffer back on. The two pass the filler's buffer back
/// and forth; the kernel then checks that the buffer it got back is the filler's first, on the frames
/// it took for it. The filler finishes with a buffer queued in a channel nobody reads, and the checker
/// faults holding a page: once both have ended, every buffer's frames and every slot are back.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum BufferDemonstration {
    /// The start of every line about typed domains, as ``TypedDomainDemonstration``'s.
    private static let lineStart = TypedDomainDemonstration.lineStart

    /// Runs the filler and the checker, writes their lines, their endings and what the kernel saw.
    static func run(writingTo console: inout Drivers.Console) {
        let openSlotsBefore = DomainRegistry.openSlotCount
        let bufferPagesBefore = KernelHeap.bufferPagesInUse
        let filler = TypedDomain(name: Filler.name)
        let checker = TypedDomain(name: Checker.name)
        let fillerChannel = ConsoleChannel(name: Filler.name)
        let checkerChannel = ConsoleChannel(name: Checker.name, sharingReadinessWith: fillerChannel)
        let fillerAccount = PageAccount(pageLimit: Filler.allowancePages)
        let checkerAccount = PageAccount(pageLimit: Checker.allowancePages)

        // The channels between them, each end held by the domain it is granted to.
        let toChecker = DomainServices.makeChannel(
            of: PageBuffer.self, capacity: 1, senderHeldBy: filler.holder, receiverHeldBy: checker.holder)
        let toFiller = DomainServices.makeChannel(
            of: PageBuffer.self, capacity: 1, senderHeldBy: checker.holder, receiverHeldBy: filler.holder)
        let toKernel = DomainServices.makeChannel(
            of: PageBuffer.self, capacity: 1, senderHeldBy: filler.holder, receiverHeldBy: .kernel)
        let returned = toKernel.second

        filler.start(
            Filler.self,
            granting: FillerGrant(
                console: DomainServices.mintConsole(writingTo: fillerChannel, heldBy: filler.holder),
                allowance: DomainServices.mintAllowance(over: fillerAccount, heldBy: filler.holder),
                toChecker: toChecker.first, fromChecker: toFiller.second, toKernel: toKernel.first))
        checker.start(
            Checker.self,
            granting: CheckerGrant(
                console: DomainServices.mintConsole(writingTo: checkerChannel, heldBy: checker.holder),
                allowance: DomainServices.mintAllowance(over: checkerAccount, heldBy: checker.holder),
                fromFiller: toChecker.second, toFiller: toFiller.first))

        // One reader for both: each waits for the other.
        ConsoleChannel.drain([fillerChannel, checkerChannel], into: &console, lineStart: lineStart)
        TypedDomainDemonstration.writeEnding(of: filler, to: &console)
        TypedDomainDemonstration.writeEnding(of: checker, to: &console)

        console.write(
            isFirstBuffer(returned.receiveWithoutWaiting(), of: fillerAccount)
                ? "SwiftOS: domains filler and checker: passed one 16 KiB buffer 100 times, and the kernel got it back on the frames it took for it\n"
                : "SwiftOS: domains filler and checker: the kernel did not get the filler's first buffer back\n")
        _ = consume returned

        let gaveAllBack =
            KernelHeap.bufferPagesInUse == bufferPagesBefore && DomainRegistry.openSlotCount == openSlotsBefore
            && fillerAccount.pagesInUse == 0 && checkerAccount.pagesInUse == 0
        console.write(
            gaveAllBack
                ? "SwiftOS: domains filler and checker: every page frame and slot came back, from a queued buffer and a fault\n"
                : "SwiftOS: domains filler and checker: a page frame or a slot was not given back\n")
    }

    /// Whether `buffer`, which the kernel holds, is the first taken from `account`: the same kernel
    /// record, so the same frames, however often it moved. Drops it.
    private static func isFirstBuffer(_ buffer: consuming PageBuffer?, of account: PageAccount) -> Bool {
        guard let buffer, let frames = DomainServices.frames(of: buffer) else {
            return false
        }

        return frames.account === account && frames.number == 1
    }
}
