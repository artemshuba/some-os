import Display
import Screen
import Support
import someOS

/// What the kernel keeps for the lives of the display domain, each a domain of its own on a fresh
/// grant: the GPU's port, the channel on which it gives the compositor a link to each life, and each
/// life's console channel and account.
///
/// Each life has an account of its own: a frame a life handed over outlives it with the compositor,
/// and counts against the life that took it until it goes back, never against the next.
///
/// A class: the supervisor's grant maker and the boot thread share one.
///
/// - Context: Thread, as kernel code.
final class DisplayLives {
    /// The lives the boot expects: one that faults on purpose, and one that shows the rest.
    static let expectedCount = 2

    /// After how many frames the first life faults on purpose.
    static let firstLifeFrameCount = 40

    /// How many frames each channel of a life's frame holds: its one frame.
    private static let frameCapacity = 1

    /// The direct profile fixes the mode and exercises a restart. EFI negotiates once.
    private let demonstration: Bool

    /// Number of frames before the direct profile's deliberate restart.
    private let faultAfter: Int

    /// After startup, require every new display to accept the current surface size.
    private(set) var mode: ScreenMode?

    /// The current driver's one-shot response during discovery.
    private var ready: Receiver<ScreenMode>?

    /// The GPU's port, which every life drives.
    let port: VirtioPort

    /// The console channels of the expected lives, made at once, so that the boot can drain them
    /// with its other domains' while they run.
    let consoles: [ConsoleChannel]

    /// The console channels of the lives past the expected, which only a fault the boot did not ask
    /// for starts: the boot drains them after the supervisor let the domain go.
    private(set) var extraConsoles: [ConsoleChannel] = []

    /// The account of each life started, in order.
    private(set) var accounts: [PageAccount] = []

    /// Whether every life after the first started on a quiet port: the device reset, nothing given
    /// to it or attached, and its line at rest.
    private(set) var laterLivesStartedQuiet = true

    /// Where the kernel gives the compositor a link to each life, until the supervisor lets the
    /// domain go.
    private var links: Sender<DisplayLink>?

    /// The lives of a display over `port`, each linked to the compositor on `links`, whose expected
    /// lives write to console channels drained together with `console`.
    init(
        over port: VirtioPort, linkingOn links: consuming Sender<DisplayLink>, drainedWith console: ConsoleChannel,
        demonstration: Bool = true, faultAfter: Int = DisplayLives.firstLifeFrameCount
    ) {
        self.demonstration = demonstration
        self.faultAfter = faultAfter
        mode = demonstration ? .demo : nil
        self.port = port
        consoles = (0..<Self.expectedCount).map { _ in
            ConsoleChannel(name: Display.name, sharingReadinessWith: console)
        }
        self.links = consume links
    }

    /// Gives the supervised driver a bounded startup window. Serial remains independent.
    func waitForMode() -> ScreenMode? {
        for _ in 0..<BootTicks.ticksPerSecond {
            if let detected = ready?.receiveWithoutWaiting() {
                mode = detected
                return detected
            }
            Scheduler.sleep(ticks: 1)
        }
        return nil
    }

    /// The grant of the next life, `domain`: its console, the port, an allowance on an account of its
    /// own, and its frame's two channels, whose other ends the compositor gets in a link. The first
    /// life faults on purpose after the configured frame count.
    func grant(for domain: TypedDomain) -> DisplayGrant {
        let life = accounts.count + 1

        if life > 1 {
            laterLivesStartedQuiet = laterLivesStartedQuiet && port.isQuiet
        }

        let account = PageAccount(pageLimit: demonstration ? Display.allowancePages : ScreenMode.maximumPages + 1)
        var notify: Sender<ScreenMode>?
        if mode == nil {
            let channel = DomainServices.makeChannel(
                of: ScreenMode.self, capacity: 1, senderHeldBy: domain.holder, receiverHeldBy: .kernel)
            ready = consume channel.second
            notify = consume channel.first
        }
        accounts.append(account)

        let frames = DomainServices.makeChannel(
            of: AttachedBuffer.self, capacity: Self.frameCapacity, senderHeldBy: domain.holder,
            receiverHeldBy: .kernel)
        let drawn = DomainServices.makeChannel(
            of: AttachedBuffer.self, capacity: Self.frameCapacity, senderHeldBy: .kernel,
            receiverHeldBy: domain.holder)

        // A link the compositor never takes closes with the channel, and the life sees its ends
        // closed.
        _ = links?.sendWithoutWaiting(DisplayLink(frames: frames.second, drawn: drawn.first))

        return DisplayGrant(
            console: DomainServices.mintConsole(writingTo: console(of: life), heldBy: domain.holder),
            device: DomainServices.mintVirtio(over: port, heldBy: domain.holder),
            allowance: DomainServices.mintAllowance(over: account, heldBy: domain.holder),
            frames: frames.first,
            drawn: drawn.second,
            faultsAfterFrames: demonstration && life == 1 ? faultAfter : nil,
            requiredMode: mode, ready: consume notify)
    }

    /// Ends the lives once the supervisor let the domain go: closes the channel of links, so that
    /// the compositor, waiting for another life, finds it closed, and the console channels of the
    /// expected lives that never started, so that the boot stops waiting for their lines.
    func end() {
        links = nil

        for channel in consoles {
            channel.closeUnused()
        }
    }

    /// The console channel of life `life`: an expected life's, or a new one.
    private func console(of life: Int) -> ConsoleChannel {
        guard life > consoles.count else {
            return consoles[life - 1]
        }

        let channel = ConsoleChannel(name: Display.name)
        extraConsoles.append(channel)
        return channel
    }
}
