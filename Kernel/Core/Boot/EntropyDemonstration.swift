import Drivers
import Entropy
import Support
import SwiftOS

/// The boot's proof that a device that writes memory on its own can be driven by a typed domain
/// that never names a physical address: the entropy domain gives the virtio entropy device page
/// buffers, and the kernel writes where they are.
///
/// The kernel runs two entropy domains over the same device, one after the other. The first gives
/// the device a page and faults before it takes it back: the kernel must reset the device before
/// the page goes back to the pool. The second has the device fill its page three times, waiting for
/// the device's interrupt. After them, every page frame, buffer and interrupt line of the driver
/// domains has come back.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum EntropyDemonstration {
    /// The start of every line about one typed domain, as ``TypedDomainDemonstration``'s.
    private static let lineStart = TypedDomainDemonstration.lineStart

    /// Runs the two entropy domains over `device`, writes their lines and what the kernel saw
    /// between and after them.
    static func run(over device: consuming VirtioDomainDevice, writingTo console: inout Drivers.Console) {
        let openSlotsBefore = DomainRegistry.openSlotCount
        let bufferPagesBefore = KernelHeap.bufferPagesInUse
        let port = VirtioPort(device)

        runFirstDomain(over: port, bufferPagesBefore: KernelHeap.bufferPagesInUse, to: &console)
        let secondGaveBack = runSecondDomain(over: port, to: &console)
        let quiet = port.isQuiet

        // The port owns the rings until its last reference goes. Count their page too.
        _ = consume port
        let returned =
            secondGaveBack && quiet && DomainRegistry.everyLineIsAtRest
            && KernelHeap.bufferPagesInUse == bufferPagesBefore && DomainRegistry.openSlotCount == openSlotsBefore

        console.write(
            returned
                ? "SwiftOS: domains under drivers: every page frame, buffer and interrupt line came back\n"
                : "SwiftOS: domains under drivers: a page frame, buffer or interrupt line was not given back\n")
    }

    /// Runs the domain that faults with a page out, and writes whether the kernel took the page back
    /// after the device's reset: one buffer taken back, the device reset and its line at rest, and
    /// the buffer pages as they were, `bufferPagesBefore`.
    private static func runFirstDomain(
        over port: VirtioPort,
        bufferPagesBefore: Int,
        to console: inout Drivers.Console
    ) {
        let account = PageAccount(pageLimit: Entropy.allowancePages)
        let faulted = isFault(runDomain(over: port, paidFrom: account, faultsOnPurpose: true, to: &console))
        let tookPageBack =
            port.buffersTakenBack == 1 && port.isQuiet && account.pagesInUse == 0
            && KernelHeap.bufferPagesInUse == bufferPagesBefore

        writeLineStart(to: &console)
        console.write(
            faulted && tookPageBack
                ? "its first domain faulted with a page out, and the kernel reset the device before it took the page back\n"
                : "its first domain did not fault, or the kernel did not take its page back\n")
    }

    /// Runs the domain that has the device fill its page, and writes whether it woke at the
    /// device's interrupts; returns whether it finished and its page came back to its allowance.
    private static func runSecondDomain(over port: VirtioPort, to console: inout Drivers.Console) -> Bool {
        let lineInterruptsBefore = InterruptPath.servedLineInterrupts
        let armingsBefore = port.line.armings
        let account = PageAccount(pageLimit: Entropy.allowancePages)
        let finished = isFinish(runDomain(over: port, paidFrom: account, faultsOnPurpose: false, to: &console))

        // The device's is the one adopted line that is ever enabled meanwhile, and the handler
        // disables it at each interrupt: at most one for each arming. The machine flags slow the
        // device to a page at a time, so the domain's later fills must wait for it.
        let lineInterrupts = InterruptPath.servedLineInterrupts - lineInterruptsBefore
        let wokeAtInterrupts = lineInterrupts >= 1 && lineInterrupts <= port.line.armings - armingsBefore

        writeLineStart(to: &console)
        console.write(
            wokeAtInterrupts
                ? "its second domain waited for the device, and woke at its interrupts, one for each wait\n"
                : "its second domain never waited for the device, or its line interrupted unarmed\n")

        return finished && account.pagesInUse == 0
    }

    /// Runs one entropy domain over `port`, its pages paid from `account`, until it ends; writes its
    /// lines and returns how it ended.
    private static func runDomain(
        over port: VirtioPort,
        paidFrom account: PageAccount,
        faultsOnPurpose: Bool,
        to console: inout Drivers.Console
    ) -> DomainEnd {
        let channel = ConsoleChannel(name: Entropy.name)
        let domain = TypedDomain(name: Entropy.name)

        domain.start(
            Entropy.self,
            granting: EntropyGrant(
                console: DomainServices.mintConsole(writingTo: channel, heldBy: domain.holder),
                device: DomainServices.mintVirtio(over: port, heldBy: domain.holder),
                allowance: DomainServices.mintAllowance(over: account, heldBy: domain.holder),
                faultsOnPurpose: faultsOnPurpose))

        let ending = domain.join()
        channel.drain(into: &console, lineStart: lineStart)
        return ending
    }

    /// Whether `ending` is a fault in the domain's own code.
    private static func isFault(_ ending: DomainEnd) -> Bool {
        if case .faultedInCode = ending {
            return true
        }

        return false
    }

    /// Whether `ending` is the domain's first task returning.
    private static func isFinish(_ ending: DomainEnd) -> Bool {
        if case .finished = ending {
            return true
        }

        return false
    }

    /// Writes the start of a line about the entropy domains, up to their name, a colon and a space.
    private static func writeLineStart(to console: inout Drivers.Console) {
        console.write(lineStart)
        console.write(Entropy.name)
        console.write(": ")
    }
}
