import Arch
import Shell
import ShellSession
import Support
import Terminal
import someOS

/// Owns console effects. The interpreter supplies text and requests, never authority.
///
/// One loop reads the console, talks to the interpreter, asks the data disk for programs and drives the foreground
/// program. None of them waits inside a turn, so Ctrl+C is seen whatever the others do.
struct ShellHost: ~Copyable {
    /// What a turn came to.
    enum Turn {
        /// Something moved, and more may be ready at once.
        case moved

        /// Nothing to do before the next tick.
        case waiting

        /// The session is over.
        case ended
    }

    private enum Step {
        case proceed
        case shutdown
        case failure(StaticString)
    }

    /// How many bytes one turn reads from the console, and how many may wait for the interpreter while it
    /// takes them. What does not fit stays in the port, so that a paste of any length reaches the
    /// interpreter whole. More than the longest command line, so that a whole line can be thrown away with
    /// its owner.
    static let inputBatch = 128

    /// How long the console is silent once a paste is over. The sender's gaps are far shorter, and a
    /// person's far longer.
    private static let silenceTicks: UInt64 = 2

    /// How long input is thrown away at most, so that a sender that never stops cannot hold the prompt.
    private static let discardTicks = BootTicks.ticksPerSecond / 2

    /// What the user reads when typed lines did not fit.
    private static let lossMessage: StaticString = "Too much typed ahead. Lines were lost."

    let lives: ShellLives
    let supervisor: Supervisor

    /// What was typed and belongs to neither the interpreter nor a program yet.
    var typeahead = Typeahead()

    /// Whether the loss of typed lines was reported since the typeahead last gave any.
    private var hasReportedLoss = false

    /// The program the interpreter waits for.
    private var foreground: ForegroundProgram?

    /// The request the interpreter waits on while the data disk is asked.
    var pending: PendingRequest?

    private var preferKeyboard = true
    private var welcomed = false
    private var result = Step.proceed

    init<Interpreter: DomainProgram>(
        _ interpreter: Interpreter.Type, rights: ShellRights, findingProgramsIn source: ProgramSource? = nil
    ) where Interpreter.Grant == ShellGrant {
        lives = ShellLives(rights: rights, findingProgramsIn: source)
        supervisor = Supervisor(TypedDomain(name: interpreter.name))
        supervisor.mayRestart = lives.mayRestart
        supervisor.whenLetGo = lives.end
        supervisor.start(interpreter, grantingEachLife: lives.grant)
    }

    /// Run one supervised interpreter and return the console for the common stop path. Programs the system does not
    /// ship are found in `source`, when there is one.
    /// - Context: Boot thread, with both optional branches already settled.
    static func run<Interpreter: DomainProgram>(
        _ interpreter: Interpreter.Type, rights: ShellRights, findingProgramsIn source: ProgramSource? = nil,
        on console: inout BootSession
    ) where Interpreter.Grant == ShellGrant {
        var host = ShellHost(interpreter, rights: rights, findingProgramsIn: source)

        while host.advance(on: &console) {}

        host.stop(on: &console)
    }

    /// Takes one turn, then gives way: at once after a turn that moved something, for a tick after one
    /// that did not. Returns false when the session is over.
    mutating func advance(on console: inout BootSession) -> Bool {
        switch step(on: &console) {
        case .moved: Scheduler.yield()
        case .waiting: Scheduler.sleep(ticks: 1)
        case .ended: return false
        }

        return true
    }

    /// One turn of the boot thread. A terminal result closes admission permanently.
    mutating func step(on console: inout BootSession) -> Turn {
        guard case .proceed = result else { return .ended }

        // A program outlives the interpreter that started it by a turn or two. Nothing else is served
        // until it is gone, so its output never mixes with a new life's.
        if foreground != nil { return serveForeground(on: &console) }
        if let pending { return serve(pending, on: &console) }

        guard !lives.failedStart, let endpoint = lives.current else {
            if supervisor.gaveUp {
                result = .failure("shell recovery failed: restart limit\n")
            } else if lives.failedStart || !welcomed {
                result = .failure("shell startup failed: ended before ready\n")
            } else {
                result = .failure("shell session failed: interpreter exited\n")
            }
            return .ended
        }

        let hasRead = readConsole(upTo: max(0, Self.inputBatch - typeahead.count), on: &console)
        let hasServed = service(endpoint, on: &console)
        guard case .proceed = result else { return .ended }
        return hasRead || hasServed ? .moved : .waiting
    }

    consuming func stop(on console: inout BootSession) {
        console.stopInput()
        supervisor.stop()
        lives.end()
        pending = nil
        if let program = foreground.take() { _ = program.finish(on: &console) }

        switch result {
        case .shutdown: console.write("Powering off\n")
        case .failure(let message): console.diagnose(message)
        case .proceed: break
        }
        supervisor.join()
    }

    // MARK: - Input

    /// Reads at most `limit` bytes the console has. Ctrl+C acts at once, ahead of everything typed
    /// before it. Returns whether there was any.
    mutating func readConsole(upTo limit: Int, on console: inout BootSession) -> Bool {
        var readCount = 0

        while readCount < limit, let (byte, source) = console.receive(preferKeyboard: preferKeyboard) {
            preferKeyboard.toggle()
            readCount += 1

            switch typeahead.receive(byte, from: source) {
            case .interrupt: interrupt(on: &console)
            case .lineLost: reportLoss(on: &console)
            case .taken, .dropped: break
            }
        }

        return readCount > 0
    }

    /// Throws away what was typed for an owner that failed, with the part of a paste that is still on
    /// its way: none of it may run as a command. Called before the next prompt, so that nothing typed at
    /// that prompt is lost.
    mutating func discardInput(on console: inout BootSession) {
        let start = InterruptPath.tickCount
        var lastArrival = start
        typeahead.discard()

        while InterruptPath.tickCount &- start < Self.discardTicks {
            if readConsole(upTo: Self.inputBatch, on: &console) {
                // What follows a Ctrl+C was typed for whoever is next.
                guard typeahead.first != Typeahead.interrupt else { return }
                typeahead.discard()
                lastArrival = InterruptPath.tickCount
                Scheduler.yield()
            } else if InterruptPath.tickCount &- lastArrival >= Self.silenceTicks {
                typeahead.clear()
                return
            } else {
                Scheduler.sleep(ticks: 1)
            }
        }
    }

    /// Stops the program, or lets the interpreter throw away the line it edits.
    private mutating func interrupt(on console: inout BootSession) {
        if foreground == nil {
            typeahead.keepInterrupt()
        } else {
            foreground?.cancel(on: &console)
        }
    }

    /// Only a program that does not read, or a request that waits for the data disk, lets the typeahead fill.
    private mutating func reportLoss(on console: inout BootSession) {
        guard !hasReportedLoss else { return }
        hasReportedLoss = true

        if foreground == nil {
            console.write(Self.lossMessage)
            console.write("\n")
        } else {
            foreground?.report(Self.lossMessage, on: &console)
        }
    }

    /// The next bytes for the interpreter, no further than the end of a line: the rest may belong to the
    /// program the line starts. Ctrl+D is among them: only the line editor knows whether it is inside a
    /// line, which it spoils.
    private mutating func nextBatch() -> ShellBytes {
        var batch = ShellBytes()

        while !batch.isFull, let byte = typeahead.next() {
            _ = batch.append(byte)
            if byte == Typeahead.lineFeed { break }
        }

        return batch
    }

    // MARK: - The foreground program

    /// One turn of the program, and its end once there is nothing more to show.
    private mutating func serveForeground(on console: inout BootSession) -> Turn {
        let hasRead = readConsole(upTo: Self.inputBatch, on: &console)
        let waitingCount = typeahead.count
        let hasMoved = foreground?.serve(from: &typeahead, on: &console) == true
        if typeahead.count < waitingCount { hasReportedLoss = false }

        if foreground?.isOver == true {
            finishForeground(on: &console)
            return .moved
        }

        console.flush(atBoundary: !hasMoved || console.needsFlush)
        return hasRead || hasMoved ? .moved : .waiting
    }

    private mutating func finishForeground(on console: inout BootSession) {
        guard let program = foreground.take() else { return }
        let endpoint = program.endpoint
        let outcome = program.finish(on: &console)
        hasReportedLoss = false

        if outcome.leavesInput {
            // The program may have ended with half a line taken. The other half is no command.
            typeahead.abandonLine()
        } else {
            discardInput(on: &console)
        }

        complete(outcome.reply, for: endpoint)
    }

    // MARK: - The interpreter

    /// Drain replies even while the interpreter is waiting for an effect or an outbox slot. Returns
    /// whether anything moved.
    private mutating func service(_ endpoint: ShellEndpoint, on console: inout BootSession) -> Bool {
        if endpoint.phase == .starting && InterruptPath.tickCount &- endpoint.started >= BootTicks.ticksPerSecond {
            result = .failure("shell startup failed: ready timeout\n")
            return false
        }

        var hasMoved = false

        for _ in 0..<ShellLimits.outbox {
            guard let message = endpoint.next() else { break }
            hasMoved = true
            handle(message, from: endpoint, on: &console)
            guard case .proceed = result else { return true }
            if foreground != nil || pending != nil { break }
            if console.needsFlush, case .prompt = message { break }
        }

        // The effect and its prompt may arrive on different turns. Present them together.
        console.flush(atBoundary: endpoint.phase == .idle || console.needsFlush)
        guard endpoint.phase == .idle, endpoint.isLive, !console.isBehind else { return hasMoved }

        let batch = nextBatch()
        guard batch.count > 0 else { return hasMoved }
        hasReportedLoss = false
        if !endpoint.submit(batch) { result = .failure("shell input failed: channel closed\n") }
        return true
    }

    /// Acts on one message. A message out of turn ends the session.
    private mutating func handle(
        _ message: ShellOutput, from endpoint: ShellEndpoint, on console: inout BootSession
    ) {
        if endpoint.phase == .starting {
            guard case .ready = message else {
                result = .failure("shell startup failed: expected ready\n")
                return
            }
            endpoint.phase = .greeting

            if welcomed {
                // The life before this one left what was typed for it.
                discardInput(on: &console)
                console.write("\n")
            } else {
                console.summary()
                welcomed = true
            }
            return
        }

        guard endpoint.phase == .processing || endpoint.phase == .greeting else {
            result = .failure("shell session failed: unsolicited message\n")
            return
        }

        switch message {
        case .ready: result = .failure("shell session failed: repeated ready\n")
        case .text(let bytes):
            for index in 0..<bytes.count { console.write(bytes[index]) }
        case .erase: console.write("\u{8} \u{8}")
        case .lineBreak: console.write("\n")
        case .prompt:
            console.begin(.prompt)
            console.write(SystemIdentity.name)
            console.write("> ")
            console.begin(.output)
        case .batchComplete: endpoint.phase = .idle
        case .request(let operation):
            guard endpoint.phase == .processing else {
                result = .failure("shell startup failed: early request\n")
                return
            }
            perform(operation, from: endpoint, on: &console)
        }
    }

    /// Check the live endpoint before doing any work, including allocation of a child writer.
    private mutating func perform(
        _ operation: ShellOperation, from endpoint: ShellEndpoint, on console: inout BootSession
    ) {
        guard endpoint.isLive else { return }

        switch operation {
        case .summary where endpoint.rights.summary:
            console.summary()
            complete(.done, for: endpoint)
        case .catalogEntry(let position):
            answerCatalogEntry(at: position, for: endpoint)
        case .launch(let request):
            switch endpoint.start(request) {
            case .started(let program): begin(program, on: &console)
            case .waiting(let launch): pending = PendingRequest(endpoint: endpoint, kind: .launch(launch))
            case .refused(let reason, let stage): refuse(reason, stage: stage, for: endpoint)
            }
        case .powerOff where endpoint.rights.powerOff:
            _ = endpoint.send(.completion(.done))
            result = .shutdown
        default:
            complete(.refused, for: endpoint)
        }
    }

    /// Puts `program` in front. A Ctrl+C typed after its command is meant for it, even when it came
    /// before the program did.
    mutating func begin(_ program: consuming ForegroundProgram, on console: inout BootSession) {
        foreground = consume program

        if typeahead.first == Typeahead.interrupt {
            _ = typeahead.next()
            foreground?.cancel(on: &console)
        }

        typeahead.startLine()
    }

    /// Tells the interpreter why its launch is refused, and, when it is for one command, for which.
    mutating func refuse(_ reason: ShellResult, stage: Int?, for endpoint: ShellEndpoint) {
        if let stage {
            answer(.stageRefusal(reason, stage: stage), for: endpoint)
        } else {
            complete(reason, for: endpoint)
        }
    }

    mutating func complete(_ result: ShellResult, for endpoint: ShellEndpoint) {
        answer(.completion(result), for: endpoint)
    }

    /// Answers the request the interpreter waits on.
    mutating func answer(_ reply: ShellInput, for endpoint: ShellEndpoint) {
        // Draining or writing may have yielded to a supervisor that revoked this grant.
        guard endpoint.isLive else { return }

        endpoint.answer(reply)

        // Let Shell finish the command without waiting an extra timer tick for its next message.
        Scheduler.yield()
    }
}
