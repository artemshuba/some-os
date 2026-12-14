import Display
import Drivers
import Support
import SwiftOS

/// The boot's proof that a screen can be driven by a typed domain that never names a physical
/// address: the display domain drives the virtio GPU and shows eight colour bars through a frame
/// attached to the device, whose memory entries the kernel writes.
///
/// The display lets its frame go while the device still backs the screen with it; the kernel keeps
/// the frame's pages until the device is reset, so the screen still shows the bars after the
/// display drew white into pages it took again. The kernel keeps the frame on the screen for
/// ``screenHold`` after the display says it is shown, so the display test can take a screenshot
/// (`make test-display`). After the display ends, the device is reset and every page is back.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum DisplayDemonstration {
    /// The start of every line about one typed domain, as ``TypedDomainDemonstration``'s.
    private static let lineStart = TypedDomainDemonstration.lineStart

    #if DISPLAY_WATCHED
        /// How long the frame stays on the screen after the display says it is shown, in a kernel
        /// built to be watched in QEMU's window (`make run-display`): time enough to resize the
        /// window, which shows the whole screen only after that, and to look at it.
        private static let screenHold = Duration.seconds(30)
    #else
        /// How long the frame stays on the screen after the display says it is shown: time enough
        /// for the display test to see the line and take its screenshot, in every boot that runs this.
        private static let screenHold = Duration.seconds(1)
    #endif

    /// How many words each of the display's channels with the kernel holds: one.
    private static let holdCapacity = 1

    /// The attached frames the display lets go of while the device could still read them: one.
    private static let framesLetGo = 1

    /// Runs the display domain over `device`, writes its lines, its ending and what the kernel saw
    /// of its frame; returns whether the device is quiet and every page of its came back.
    static func run(over device: consuming VirtioDomainDevice, writingTo console: inout Drivers.Console) -> Bool {
        let port = VirtioPort(device)
        let display = TypedDomain(name: Display.name)
        let channel = ConsoleChannel(name: Display.name)
        let account = PageAccount(pageLimit: Display.allowancePages)

        // The display says its frame is shown on one, and waits on the other until the kernel
        // closes it.
        let shown = DomainServices.makeChannel(
            of: Bool.self, capacity: holdCapacity, senderHeldBy: display.holder, receiverHeldBy: .kernel)
        let hold = DomainServices.makeChannel(
            of: Bool.self, capacity: holdCapacity, senderHeldBy: .kernel, receiverHeldBy: display.holder)
        let screen = ScreenHold(shown: shown.second, hold: hold.first)
        Task { await screen.keep(for: screenHold) }

        display.start(
            Display.self,
            granting: DisplayGrant(
                console: DomainServices.mintConsole(writingTo: channel, heldBy: display.holder),
                device: DomainServices.mintVirtio(over: port, heldBy: display.holder),
                allowance: DomainServices.mintAllowance(over: account, heldBy: display.holder),
                shown: shown.first,
                hold: hold.second))

        channel.drain(into: &console, lineStart: lineStart)
        TypedDomainDemonstration.writeEnding(of: display, to: &console)
        screen.done.wait()

        console.write(
            port.attachmentsKeptUntilReset == framesLetGo
                ? "SwiftOS: display: the frame its domain let go of went back only after its device was reset\n"
                : "SwiftOS: display: the frame its domain let go of did not wait for its device to be reset\n")

        let quiet = port.isQuiet
        _ = consume port
        return quiet && account.pagesInUse == 0
    }
}
