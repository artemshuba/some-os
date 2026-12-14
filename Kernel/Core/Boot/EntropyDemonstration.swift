import Drivers
import Entropy
import Support
import SwiftOS

/// The boot's proof that a device that writes memory on its own can be driven by a typed domain
/// that never names a physical address: the entropy domain gives the virtio entropy device page
/// buffers, and the kernel writes where they are.
///
/// The kernel runs one entropy domain under a supervisor that starts each life on a fresh grant.
/// The first life gives the device a page and faults before it takes it back. Before the second
/// life's grant is made, the kernel must have reset the device and taken the page back, so the
/// second life's one-page allowance is whole: it has the device fill its page three times, waiting
/// for the device's interrupt. After them, every page frame, buffer and interrupt line of the
/// driver domains has come back.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum EntropyDemonstration {
    /// The start of every line about one typed domain, as ``TypedDomainDemonstration``'s.
    private static let lineStart = TypedDomainDemonstration.lineStart

    /// How many lives the domain has: one that faults, and one that fills its page.
    private static let lifeCount = 2

    /// Runs the supervised entropy domain over `device`, writes its lines and what the kernel saw
    /// between its lives and after them.
    static func run(over device: consuming VirtioDomainDevice, writingTo console: inout Drivers.Console) {
        let openSlotsBefore = DomainRegistry.openSlotCount
        let bufferPagesBefore = KernelHeap.bufferPagesInUse
        let port = VirtioPort(device)

        let gaveBack = runSupervised(over: port, to: &console)
        let quiet = port.isQuiet

        // The port owns the rings until its last reference goes. Count their page too.
        _ = consume port
        let returned =
            gaveBack && quiet && DomainRegistry.everyLineIsAtRest
            && KernelHeap.bufferPagesInUse == bufferPagesBefore && DomainRegistry.openSlotCount == openSlotsBefore

        console.write(
            returned
                ? "SwiftOS: domains under drivers: every page frame, buffer and interrupt line came back\n"
                : "SwiftOS: domains under drivers: a page frame, buffer or interrupt line was not given back\n")
    }

    /// Runs the entropy domain's two lives over `port`, writes whether the second started on a reset
    /// device and a whole allowance, and whether it woke at the device's interrupts; returns whether
    /// it finished and its page came back to its allowance.
    private static func runSupervised(over port: VirtioPort, to console: inout Drivers.Console) -> Bool {
        let account = PageAccount(pageLimit: Entropy.allowancePages)
        let bufferPagesBefore = KernelHeap.bufferPagesInUse
        let lineInterruptsBefore = InterruptPath.servedLineInterrupts
        let armingsBefore = port.line.armings
        let supervisor = Supervisor(TypedDomain(name: Entropy.name))
        var livesStarted = 0
        var handedOverWhole = false

        // A console channel closes with its writer, at its life's end: each life writes to one of
        // its own.
        var channels: [ConsoleChannel] = []

        supervisor.start(Entropy.self) { domain in
            livesStarted += 1

            // What the next life gets: its last life's page taken back from a reset device.
            if livesStarted == lifeCount {
                handedOverWhole =
                    port.buffersTakenBack == 1 && port.isQuiet && account.pagesInUse == 0
                    && KernelHeap.bufferPagesInUse == bufferPagesBefore
            }

            let channel = ConsoleChannel(name: Entropy.name)
            channels.append(channel)

            return EntropyGrant(
                console: DomainServices.mintConsole(writingTo: channel, heldBy: domain.holder),
                device: DomainServices.mintVirtio(over: port, heldBy: domain.holder),
                allowance: DomainServices.mintAllowance(over: account, heldBy: domain.holder),
                faultsOnPurpose: livesStarted == 1)
        }

        supervisor.join()

        for channel in channels {
            channel.drain(into: &console, lineStart: lineStart)
        }

        let endings = supervisor.recentEndings
        let faultedThenFinished =
            livesStarted == lifeCount && endings.count == lifeCount && isFault(endings[0]) && isFinish(endings[1])

        writeLineStart(to: &console)
        console.write(
            faultedThenFinished && handedOverWhole
                ? "its first life faulted with a page out, and its next life started on a fresh grant, the device reset and its allowance whole\n"
                : "its first life did not fault, or its next life started on what the first left\n")

        // The device's is the one adopted line that is ever enabled meanwhile, and the handler
        // disables it at each interrupt: at most one for each arming. The machine flags slow the
        // device to a page at a time, so the second life's later fills must wait for it.
        let lineInterrupts = InterruptPath.servedLineInterrupts - lineInterruptsBefore
        let wokeAtInterrupts = lineInterrupts >= 1 && lineInterrupts <= port.line.armings - armingsBefore

        writeLineStart(to: &console)
        console.write(
            wokeAtInterrupts
                ? "its second life waited for the device, and woke at its interrupts, one for each wait\n"
                : "its second life never waited for the device, or its line interrupted unarmed\n")

        return faultedThenFinished && account.pagesInUse == 0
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
