import Arch
import Shell
import ShellSession
import Support
import Terminal
import someOS

/// Owns console effects. The interpreter supplies text and requests, never authority.
struct ShellHost: ~Copyable {
    private enum Step {
        case proceed
        case shutdown
        case failure(StaticString)
    }

    /// Run one supervised interpreter and return the console for the common stop path.
    /// - Context: Boot thread, with both optional branches already settled.
    static func run<Interpreter: DomainProgram>(
        _ interpreter: Interpreter.Type, rights: ShellRights, on console: inout BootSession
    ) where Interpreter.Grant == ShellGrant {
        var host = ShellHost(interpreter, rights: rights)
        while host.step(on: &console) { Scheduler.sleep(ticks: 1) }
        host.stop(on: &console)
    }

    let lives: ShellLives
    let supervisor: Supervisor
    private var preferKeyboard = true
    private var welcomed = false
    private var result = Step.proceed

    init<Interpreter: DomainProgram>(_ interpreter: Interpreter.Type, rights: ShellRights)
    where Interpreter.Grant == ShellGrant {
        lives = ShellLives(rights: rights)
        supervisor = Supervisor(TypedDomain(name: interpreter.name))
        supervisor.mayRestart = lives.mayRestart
        supervisor.whenLetGo = lives.end
        supervisor.start(interpreter, grantingEachLife: lives.grant)
    }

    /// One turn of the boot thread. A terminal result closes admission permanently.
    mutating func step(on console: inout BootSession) -> Bool {
        guard case .proceed = result else { return false }
        guard !lives.failedStart, let endpoint = lives.current else {
            if supervisor.gaveUp {
                result = .failure("shell recovery failed: restart limit\n")
            } else if lives.failedStart || !welcomed {
                result = .failure("shell startup failed: ended before ready\n")
            } else {
                result = .failure("shell session failed: interpreter exited\n")
            }
            return false
        }
        result = Self.service(endpoint, on: &console, welcomed: &welcomed, preferKeyboard: &preferKeyboard)
        if case .proceed = result { return true }
        return false
    }

    consuming func stop(on console: inout BootSession) {
        console.stopInput()
        supervisor.stop()
        lives.end()
        switch result {
        case .shutdown: console.write("Powering off\n")
        case .failure(let message): console.diagnose(message)
        case .proceed: break
        }
        supervisor.join()
    }

    /// Drain replies even while the interpreter is waiting for an effect or an outbox slot.
    private static func service(
        _ endpoint: ShellEndpoint, on console: inout BootSession, welcomed: inout Bool,
        preferKeyboard: inout Bool
    ) -> Step {
        if endpoint.phase == .starting && InterruptPath.tickCount &- endpoint.started >= BootTicks.ticksPerSecond {
            return .failure("shell startup failed: ready timeout\n")
        }
        for _ in 0..<ShellLimits.outbox {
            guard let message = endpoint.next() else { break }
            if endpoint.phase == .starting {
                guard case .ready = message else { return .failure("shell startup failed: expected ready\n") }
                endpoint.phase = .greeting
                if welcomed {
                    console.write("\n")
                } else {
                    console.summary()
                    welcomed = true
                }
                continue
            }
            guard endpoint.phase == .processing || endpoint.phase == .greeting else {
                return .failure("shell session failed: unsolicited message\n")
            }
            switch message {
            case .ready: return .failure("shell session failed: repeated ready\n")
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
                guard endpoint.phase == .processing else { return .failure("shell startup failed: early request\n") }
                let step = perform(operation, from: endpoint, on: &console)
                guard case .proceed = step else { return step }
            }
            if console.needsFlush, case .prompt = message { break }
        }

        // The effect and its prompt may arrive on different ticks. Present them together.
        console.flush(atBoundary: endpoint.phase == .idle || console.needsFlush)
        guard endpoint.phase == .idle, endpoint.isLive else { return .proceed }
        var batch = ShellBytes()
        while !batch.isFull, let byte = console.receive(preferKeyboard: preferKeyboard) {
            preferKeyboard.toggle()
            _ = batch.append(byte)
        }
        if batch.count > 0 && !endpoint.submit(batch) {
            return .failure("shell input failed: channel closed\n")
        }
        return .proceed
    }

    /// Check the live endpoint before doing any work, including allocation of a child writer.
    private static func perform(
        _ operation: ShellOperation, from endpoint: ShellEndpoint, on console: inout BootSession
    ) -> Step {
        guard endpoint.isLive else { return .proceed }
        let reply: ShellResult
        switch operation {
        case .summary where endpoint.rights.summary:
            console.summary()
            reply = .done
        case .launch(let request):
            switch endpoint.start(request) {
            case .started(let program): reply = program.finish(on: &console)
            case .refused(let reason): reply = reason
            }
        case .powerOff where endpoint.rights.powerOff:
            _ = endpoint.send(.completion(.done))
            return .shutdown
        default:
            reply = .refused
        }
        // Draining or writing may have yielded to a supervisor that revoked this grant.
        guard endpoint.isLive else { return .proceed }
        guard endpoint.send(.completion(reply)) else { return .failure("shell reply failed: channel full\n") }
        // Let Shell finish the command without waiting an extra timer tick for its prompt.
        Scheduler.yield()
        return .proceed
    }
}
