import Arch
import Shell
import ShellSession
import ShellSyntax
import Support
import someOS

/// One life, shared by the boot thread and the supervisor under the kernel lock.
final class ShellEndpoint {
    enum Phase { case starting, greeting, idle, processing, ended }

    let rights: ShellRights

    /// Where installed programs are found; nil for a session without a data disk.
    let source: ProgramSource?

    let started = InterruptPath.tickCount
    var phase = Phase.starting

    /// The boxes of the launch in front, until they are joined. The end of this life stops them all.
    var programs: [HardwareDomain] = []

    private(set) var input: Sender<ShellInput>?
    private(set) var output: Receiver<ShellOutput>?

    /// Whether a program was started for the batch in hand. A batch holds one command at most, so a second
    /// request in it is not one the user made, even once the first one's program was joined.
    private var hasStartedProgram = false

    /// The answer there was no room for, because the interpreter has not taken the one before it.
    private var owedAnswer: ShellInput?

    init(rights: ShellRights, findingProgramsIn source: ProgramSource? = nil) {
        self.rights = rights
        self.source = source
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

    /// The interpreter's next message. While an answer is still owed there is none: an interpreter that
    /// asks again before it took its answer waits, and the answers keep the order of the requests.
    func next() -> ShellOutput? {
        guard isLive else { return nil }

        if let owedAnswer {
            guard send(owedAnswer) else { return nil }
            self.owedAnswer = nil
        }

        return output?.receiveWithoutWaiting()
    }

    func send(_ message: ShellInput) -> Bool {
        isLive && input?.sendWithoutWaiting(message) == true
    }

    /// Answers the request that ``next()`` gave last, at once or as soon as there is room.
    func answer(_ reply: ShellInput) {
        if !send(reply) { owedAnswer = reply }
    }

    /// Admit a single batch. Only the matching boundary permits the next one.
    func submit(_ batch: ShellBytes) -> Bool {
        guard phase == .idle, send(.bytes(batch)) else { return false }
        phase = .processing
        hasStartedProgram = false
        return true
    }

    /// Starts the programs `request` names when this life has the right to each and the batch in hand has
    /// started none. With a name the system does not ship, the data disk is asked first.
    func start(_ request: ShellLaunch) -> ShellAdmission {
        guard phase == .processing, isLive, !hasStartedProgram else { return .refused(.refused, stage: nil) }

        if let source, let launch = InstalledLaunch(request, by: rights, from: source) {
            return .waiting(launch)
        }

        switch rights.decision(on: request) {
        case .refused(let reason, let stage): return .refused(reason, stage: stage)
        case .granted(let stages): return .started(start(stages.compactMap { $0.prepared }))
        }
    }

    /// Starts `stages`, every one of which this life has the right to.
    func start(_ stages: [PreparedStage]) -> ForegroundProgram {
        hasStartedProgram = true
        return ForegroundProgram(stages, for: self)
    }

    /// The boot thread may be draining the programs while the supervisor revokes this life.
    /// Only that reader joins them, before it can admit another life.
    func end() {
        phase = .ended
        input = nil
        output = nil
        owedAnswer = nil
        for program in programs { program.stop() }
    }
}

/// Grant creation never waits for the old child or for the new interpreter's readiness.
final class ShellLives {
    private let rights: ShellRights
    private let source: ProgramSource?
    private(set) var current: ShellEndpoint?
    private(set) var failedStart = false

    init(rights: ShellRights, findingProgramsIn source: ProgramSource?) {
        self.rights = rights
        self.source = source
    }

    /// A startup fault is terminal. Do not spend the restart budget or mint a new grant.
    func mayRestart() -> Bool {
        guard let current else { return false }
        return current.phase != .starting && current.phase != .ended
    }

    func grant(for domain: TypedDomain) -> ShellGrant {
        end()
        let next = ShellEndpoint(rights: rights, findingProgramsIn: source)
        current = next
        return next.grant(to: domain)
    }

    func end() {
        if current?.phase == .starting { failedStart = true }
        current?.end()
        current = nil
    }
}
