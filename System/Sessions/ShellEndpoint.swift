import Arch
import Shell
import ShellSession
import Support
import someOS

/// The profile grants operations to one server endpoint. A number in a message grants nothing.
struct ShellRights {
    let summary: Bool
    let version: Bool
    let powerOff: Bool

    func allows(_ operation: ShellOperation) -> Bool {
        switch operation {
        case .summary: summary
        case .launch(let id): version && id == BundledProgram.version.rawValue
        case .powerOff: powerOff
        }
    }
}

/// One life, shared by the boot thread and the supervisor under the kernel lock.
final class ShellEndpoint {
    enum Phase { case starting, greeting, idle, processing, ended }

    let rights: ShellRights
    let started = InterruptPath.tickCount
    var phase = Phase.starting
    var child: HardwareDomain?
    private var input: Sender<ShellInput>?
    private var output: Receiver<ShellOutput>?

    init(rights: ShellRights) {
        self.rights = rights
    }

    /// The kernel keeps the opposite ends. There is no console or device in the grant.
    func grant(to domain: TypedDomain) -> ShellGrant {
        let inbox = DomainServices.makeChannel(
            of: ShellInput.self, capacity: ShellLimits.inbox, senderHeldBy: .kernel, receiverHeldBy: domain.holder)
        let outbox = DomainServices.makeChannel(
            of: ShellOutput.self, capacity: ShellLimits.outbox, senderHeldBy: domain.holder, receiverHeldBy: .kernel)
        input = consume inbox.first
        output = consume outbox.second
        return ShellGrant(input: inbox.second, output: outbox.first)
    }

    /// A dead sender can still have requests queued. Never dispatch those requests.
    var isLive: Bool { phase != .ended && output?.isAbandoned == false }

    func next() -> ShellOutput? {
        guard isLive else { return nil }
        return output?.receiveWithoutWaiting()
    }

    func send(_ message: ShellInput) -> Bool {
        isLive && input?.sendWithoutWaiting(message) == true
    }

    /// The boot thread may be draining the child while the supervisor revokes this life.
    /// Only that reader joins the child, before it can admit another life.
    func end() {
        phase = .ended
        input = nil
        output = nil
        child?.stop()
    }
}

/// Grant creation never waits for the old child or for the new interpreter's readiness.
final class ShellLives {
    private let rights: ShellRights
    private(set) var current: ShellEndpoint?
    private(set) var failedStart = false

    init(rights: ShellRights) {
        self.rights = rights
    }

    func grant(for domain: TypedDomain) -> ShellGrant {
        end()
        let next = ShellEndpoint(rights: rights)
        current = next
        return next.grant(to: domain)
    }

    func end() {
        if current?.phase == .starting { failedStart = true }
        current?.end()
        current = nil
    }
}
