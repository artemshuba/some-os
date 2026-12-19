import Compositor
import Display
import Drivers
import Painter
import Screen
import Support
import someOS

/// The boot's proof that what the screen shows outlives the driver that shows it: three typed
/// domains bring a starting screen, the Swift bird with a bar under it that fills over 120 frames,
/// to the virtio GPU, and the display's first life faults on purpose halfway.
///
/// The painter draws into two surfaces of its own pages and sends them, uncopied, to the compositor;
/// the compositor copies each into the frame the display attached to the device and handed over,
/// and the display has the screen show it. The kernel supervises the display on a fresh grant for
/// each life (invariant 25), and gives the compositor a link to each life. The first life faults
/// after frame 40 with its frame handed over: the device's reset ends the frame's attachment, and
/// the frame goes back once the compositor drops it. The compositor shows frame 41 through the
/// second life; the painter only waits a little longer.
///
/// The kernel keeps the last frame on the screen for ``screenHold`` after the compositor says it is
/// shown, so the display test can take a screenshot (`make test-display`). After the domains end,
/// the device is reset and every page is back.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum DisplayDemonstration {
    /// The start of every line about one typed domain, as ``TypedDomainDemonstration``'s.
    private static let lineStart = TypedDomainDemonstration.lineStart

    #if DISPLAY_WATCHED
        /// How long the last frame stays on the screen after the compositor says it is shown, in a
        /// kernel built to be watched in QEMU's window (`make run-display`): time enough to resize
        /// the window, which shows the whole screen only after that, and to look at it.
        private static let screenHold = Duration.seconds(30)
    #else
        /// How long the last frame stays on the screen after the compositor says it is shown: time
        /// enough for the display test to see the line and take its screenshot, in every boot that
        /// runs this.
        private static let screenHold = Duration.seconds(1)
    #endif

    /// How many words each of the compositor's channels with the kernel holds: one.
    private static let holdCapacity = 1

    /// How many surfaces each channel between the painter and the compositor holds: all of them.
    private static let surfaceCapacity = 2

    /// Stop the first display after it has returned this many frames.
    private static let firstLifeFrameCount = 40

    /// How many links to the display's lives wait at most: one for each expected life.
    private static let linkCapacity = DisplayLives.expectedCount

    /// The attached frames the compositor lets go of while the device could still read them: one.
    private static let framesLetGo = 1

    /// The attachments a reset ends while their frames are held elsewhere: the first life's frame.
    private static let attachmentsEndedByReset = 1

    /// Runs the painter, the compositor and the supervised display over `device`, writes their lines
    /// and what the kernel saw of the display's lives and frames; returns whether the device is
    /// quiet and every page came back.
    static func run(over device: consuming VirtioDomainDevice, writingTo console: inout Drivers.Console) -> Bool {
        let port = VirtioPort(device)
        let painter = TypedDomain(name: Painter.name)
        let compositor = TypedDomain(name: Compositor.name)
        let painterConsole = ConsoleChannel(name: Painter.name)
        let compositorConsole = ConsoleChannel(name: Compositor.name, sharingReadinessWith: painterConsole)
        let painterAccount = PageAccount(pageLimit: Painter.allowancePages)

        // The kernel gives the compositor a link to each life of the display, until the supervisor
        // lets the display go.
        let links = DomainServices.makeChannel(
            of: DisplayLink.self, capacity: linkCapacity, senderHeldBy: .kernel, receiverHeldBy: compositor.holder)
        let lives = DisplayLives(
            over: port, linkingOn: links.first, drainedWith: painterConsole,
            requiredMode: .demo, faultAfter: firstLifeFrameCount)
        let supervisor = Supervisor(TypedDomain(name: Display.name))
        supervisor.whenLetGo = { lives.end() }

        // The surfaces go to the compositor drawn, and come back shown.
        let surfaces = DomainServices.makeChannel(
            of: Surface.self, capacity: surfaceCapacity, senderHeldBy: painter.holder,
            receiverHeldBy: compositor.holder)
        let shown = DomainServices.makeChannel(
            of: Surface.self, capacity: surfaceCapacity, senderHeldBy: compositor.holder,
            receiverHeldBy: painter.holder)

        // The compositor says the last frame is shown on one, and waits on the other until the
        // kernel closes it.
        let lastShown = DomainServices.makeChannel(
            of: Bool.self, capacity: holdCapacity, senderHeldBy: compositor.holder, receiverHeldBy: .kernel)
        let hold = DomainServices.makeChannel(
            of: Bool.self, capacity: holdCapacity, senderHeldBy: .kernel, receiverHeldBy: compositor.holder)
        let screen = ScreenHold(shown: lastShown.second, hold: hold.first)
        Task { await screen.keep(for: screenHold) }

        compositor.start(
            Compositor.self,
            granting: CompositorGrant(
                console: DomainServices.mintConsole(writingTo: compositorConsole, heldBy: compositor.holder),
                surfaces: surfaces.second,
                shown: shown.first,
                displays: links.second,
                lastShown: lastShown.first,
                hold: hold.second))
        supervisor.start(Display.self, grantingEachLife: lives.grant)
        painter.start(
            Painter.self,
            granting: PainterGrant(
                console: DomainServices.mintConsole(writingTo: painterConsole, heldBy: painter.holder),
                allowance: DomainServices.mintAllowance(over: painterAccount, heldBy: painter.holder),
                surfaces: surfaces.first,
                shown: shown.second))

        ConsoleChannel.drain(
            [painterConsole, compositorConsole] + lives.consoles, into: &console, lineStart: lineStart)
        TypedDomainDemonstration.writeEnding(of: painter, to: &console)
        TypedDomainDemonstration.writeEnding(of: compositor, to: &console)
        supervisor.join()

        for channel in lives.extraConsoles {
            channel.drain(into: &console, lineStart: lineStart)
        }

        screen.done.wait()
        writeLives(of: supervisor, lives, to: &console)
        writeFrames(of: port, to: &console)

        let quiet = port.isQuiet
        let pagesBack = painterAccount.pagesInUse == 0 && lives.accounts.allSatisfy { $0.pagesInUse == 0 }
        _ = consume port
        return quiet && pagesBack
    }

    /// Writes how each life of the display ended, and whether the first faulted and the next started
    /// on a fresh grant over a reset device.
    private static func writeLives(of supervisor: Supervisor, _ lives: DisplayLives, to console: inout Drivers.Console)
    {
        let endings = supervisor.recentEndings

        for ending in endings {
            console.writeDiagnostic(lineStart)
            console.write(Display.name)
            console.write(": ")
            ending.write(to: &console)
            console.write("\n")
        }

        let faultedThenFinished =
            lives.accounts.count == DisplayLives.expectedCount && endings.count == DisplayLives.expectedCount
            && endings[0].isFaultInCode && endings[1].isFinish

        console.writeDiagnostic(
            faultedThenFinished && lives.laterLivesStartedQuiet
                ? "display: its first life faulted, and its next life started on a fresh grant over a reset device\n"
                : "display: its first life did not fault, or its next life started on what the first left\n")
    }

    /// Writes what the kernel saw of the frames attached to the device behind `port`.
    private static func writeFrames(of port: VirtioPort, to console: inout Drivers.Console) {
        console.writeDiagnostic(
            port.attachmentsEndedByReset == attachmentsEndedByReset
                ? "display: the frame the first life handed over stopped being attached when the device was reset\n"
                : "display: the resets of the device did not end exactly one attachment, that of the frame of the first life\n"
        )
        console.writeDiagnostic(
            port.attachmentsKeptUntilReset == framesLetGo
                ? "display: the frame the compositor let go of went back only after its device was reset\n"
                : "display: the frame the compositor let go of did not wait for its device to be reset\n")
    }
}
