import Compositor
import Display
import Drivers
import Screen
import Support
import Terminal
import someOS

/// The boot thread owns the entire branch, including partial starts. Only the display restarts.
struct GraphicalOutput: ~Copyable {
    private enum Phase { case starting, ready, stopping, ended }

    private let compositor: TypedDomain
    private let lives: DisplayLives
    private let display = Supervisor(TypedDomain(name: Display.name))
    private var terminal: TypedDomain?
    private var stream: Sender<TerminalPacket>?
    private var presented: Receiver<Int>?
    private var phase = Phase.starting

    /// A busy terminal can combine several input batches into the same frame.
    private var outstanding = 0

    /// How many batches may be unpresented before the sender waits. Each is at most 16 packets and a few
    /// more, so this many leave room in the terminal's channel.
    private static let batchesInFlight = 4

    private var lastProgress: UInt64 = 0
    private static let presentationLimit = 2 * BootTicks.ticksPerSecond

    var mode: ScreenMode? { lives.mode }

    /// Whether more output should wait for a frame.
    var isBehind: Bool { outstanding >= Self.batchesInFlight }

    private init(_ compositor: TypedDomain, _ lives: DisplayLives) {
        self.compositor = compositor
        self.lives = lives
        display.whenLetGo = lives.end
        display.start(Display.self, grantingEachLife: lives.grant)
    }

    /// Missing hardware consumes no startup budget.
    static func start(_ device: consuming VirtioDomainDevice?, serial: inout Drivers.Console) -> GraphicalOutput? {
        guard let device else { return nil }
        guard let port = try? VirtioPort(opening: device) else {
            serial.writeDiagnostic("display setup failed, serial only\n")
            return nil
        }
        return start(over: port, using: Compositor.self, terminal: Terminal.self, serial: &serial)
    }

    /// Allocate links before starting Display. Its first frame can arrive before mode negotiation ends.
    static func start<Renderer: DomainProgram, Client: DomainProgram>(
        over port: VirtioPort, using renderer: Renderer.Type, terminal: Client.Type,
        serial: inout Drivers.Console,
        terminalPages: Int = ScreenMode.maximumPages, capacity: Int = 128
    ) -> GraphicalOutput? where Renderer.Grant == CompositorGrant, Client.Grant == TerminalGrant {
        let compositor = TypedDomain(name: renderer.name)
        let console = ConsoleChannel(name: renderer.name)
        let links = DomainServices.makeChannel(
            of: DisplayLink.self, capacity: DisplayLives.expectedCount, senderHeldBy: .kernel,
            receiverHeldBy: compositor.holder)
        let lives = DisplayLives(over: port, linkingOn: links.first, drainedWith: console)
        var branch = GraphicalOutput(compositor, lives)

        guard let mode = lives.waitForMode() else {
            let ended = lives.hasEnded
            compositor.endUnstarted(for: "display unavailable")
            branch.stop()
            serial.writeDiagnostic(
                ended ? "display unavailable, serial only\n" : "display timeout, serial only\n")
            return nil
        }

        if let failure = branch.connect(
            mode, renderer, terminal, console, links.second,
            pages: min(mode.pages, terminalPages), capacity: capacity)
        {
            branch.stop()
            serial.writeDiagnostic(failure)
            return nil
        }
        serial.writeDiagnostic("display online ")
        serial.write(decimal: mode.width)
        serial.write("x")
        serial.write(decimal: mode.height)
        serial.write("\n")
        return branch
    }

    /// Allocation precedes readiness. The first presentation stays off the serial startup path.
    private mutating func connect<Renderer: DomainProgram, Client: DomainProgram>(
        _ mode: ScreenMode, _ renderer: Renderer.Type, _ client: Client.Type, _ console: ConsoleChannel,
        _ links: consuming Receiver<DisplayLink>, pages: Int, capacity: Int
    ) -> StaticString? where Renderer.Grant == CompositorGrant, Client.Grant == TerminalGrant {
        let terminal = TypedDomain(name: client.name)
        self.terminal = terminal
        let ready = DomainServices.makeChannel(
            of: Bool.self, capacity: 1, senderHeldBy: terminal.holder, receiverHeldBy: .kernel)
        let input = DomainServices.makeChannel(
            of: TerminalPacket.self, capacity: capacity, senderHeldBy: .kernel, receiverHeldBy: terminal.holder)
        let progress = DomainServices.makeChannel(
            of: Int.self, capacity: 1, senderHeldBy: terminal.holder, receiverHeldBy: .kernel)
        let surfaces = DomainServices.makeChannel(
            of: Surface.self, capacity: 1, senderHeldBy: terminal.holder, receiverHeldBy: compositor.holder)
        let shown = DomainServices.makeChannel(
            of: Surface.self, capacity: 1, senderHeldBy: compositor.holder, receiverHeldBy: terminal.holder)
        stream = consume input.first
        presented = consume progress.second
        compositor.start(
            renderer,
            granting: CompositorGrant(
                console: DomainServices.mintConsole(writingTo: console, heldBy: compositor.holder),
                surfaces: surfaces.second, shown: shown.first, displays: links))
        terminal.start(
            client,
            granting: TerminalGrant(
                mode: mode,
                allowance: DomainServices.mintAllowance(
                    over: PageAccount(pageLimit: pages), heldBy: terminal.holder),
                ready: ready.first, input: input.second, presented: progress.first,
                surfaces: surfaces.first, shown: shown.second))
        let start = InterruptPath.tickCount
        while InterruptPath.tickCount &- start < BootTicks.ticksPerSecond {
            let allocated = ready.second.receiveWithoutWaiting()
            if allocated == false { return "terminal unavailable, serial only\n" }
            if ready.second.isAbandoned || lives.hasEnded { return "terminal startup failed, serial only\n" }
            if allocated == true {
                phase = .ready
                return nil
            }
            Scheduler.sleep(ticks: 1)
        }
        return "terminal timeout, serial only\n"
    }

    /// A full or closed channel never blocks the serial writer.
    mutating func send(_ packet: TerminalPacket) -> Bool {
        guard phase == .ready, stream?.sendWithoutWaiting(packet) == true else { return false }
        if packet.present {
            if outstanding == 0 { lastProgress = InterruptPath.tickCount }
            outstanding += 1
        }
        return true
    }

    /// New input cannot extend an outstanding frame's deadline. Only a returned surface can.
    mutating func poll() -> Bool {
        guard phase == .ready, !lives.hasEnded, presented?.isAbandoned == false else { return false }
        if let batches = presented?.receiveWithoutWaiting() {
            guard batches > 0, batches <= outstanding else { return false }
            outstanding -= batches
            lastProgress = InterruptPath.tickCount
        }
        return outstanding == 0 || InterruptPath.tickCount &- lastProgress < Self.presentationLimit
    }

    /// A final frame can use the current driver but must never acquire a new one.
    func suppressRestarts() {
        display.suppressRestarts()
    }

    /// Give the last reply one bounded chance to reach the screen.
    mutating func drain() -> Bool {
        let start = InterruptPath.tickCount
        while outstanding > 0 {
            guard poll(), InterruptPath.tickCount &- start < Self.presentationLimit else { return false }
            if outstanding > 0 { Scheduler.sleep(ticks: 1) }
        }
        return true
    }

    /// Close input and signal every peer before waiting for a blocked writer or a lent surface.
    mutating func stop() {
        guard phase != .ended && phase != .stopping else { return }
        phase = .stopping
        stream = nil
        terminal?.stop()
        compositor.stop()
        display.stop()
        _ = terminal?.join()
        _ = compositor.join()
        display.join()
        presented = nil
        phase = .ended
    }
}
