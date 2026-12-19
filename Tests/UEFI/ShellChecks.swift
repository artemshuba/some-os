import Arch
import Shell
import ShellSession
import Support
import someOS

/// The host checks the entire transcript. Drive the timing-sensitive turns on the boot thread.
enum ShellCheck {
    case unlisted, malformed, noLaunch, noSummary, noPower, failure, partial, blocked, limit, stopRecovery, exit

    private var rights: ShellRights {
        var catalog = [ShellProgram.version]
        if self == .failure { catalog.append(ShellProgram(program: .exhaustion, name: "exhaustion")) }
        if self == .blocked { catalog.append(ShellProgram(program: .flooder, name: "flooder")) }
        return ShellRights(
            summary: self != .noSummary, catalog: catalog,
            launches: self == .noLaunch ? [] : catalog.map { $0.program },
            powerOff: self != .noPower)
    }

    func run(on console: inout BootSession) {
        if self == .partial { checkBufferedRequest() }
        var host = ShellHost(ExercisedShell.self, rights: rights)
        let supervisor = host.supervisor
        let lives = host.lives
        let identifiers = KernelHeap.boxIdentifiersInUse
        let first = idle(&host, on: &console)
        console.drain()
        let before = KernelHoldings.now
        // Every box needs a fresh holder, even if it exits before the next snapshot.
        guard case .domain(let holder) = DomainRegistry.newHolder() else { panic("invalid holder") }
        switch self {
        case .unlisted: submit(.unlisted, to: first)
        case .malformed: submit(.malformed, to: first)
        case .noLaunch: submit("version\r", to: first)
        case .noSummary: submit("about\r", to: first)
        case .noPower: submit("shutdown\r", to: first)
        case .failure: submit(.exhaustion, to: first)
        case .partial:
            submit("shut", to: first)
            _ = idle(&host, on: &console)
            guard let stale = try? first.input?.duplicate() else { panic("cannot retain old sender") }
            fault(first, in: lives)
            guard !stale.sendWithoutWaiting(.bytes(bytes("shutdown\r"))), !first.isLive,
                first.input == nil, first.output == nil
            else { panic("old shell grant survived replacement") }
            submit("down\r", to: idle(&host, on: &console))
        case .blocked:
            stopWriter(first, in: lives, on: &console)
        case .limit:
            let start = InterruptPath.tickCount
            for _ in 0...Supervisor.restartLimit {
                fault(idle(&host, on: &console), in: lives)
            }
            guard supervisor.gaveUp, supervisor.endedLifeCount == Supervisor.restartLimit + 1,
                InterruptPath.tickCount &- start < Supervisor.restartWindowTicks, !host.step(on: &console)
            else { panic("shell restart budget not enforced") }
        case .stopRecovery:
            fault(first, in: lives)
            guard lives.current?.phase == .starting else { panic("missed shell recovery") }
        case .exit:
            submit(.exit, to: first)
            wait("shell did not exit") { lives.current == nil }
            guard !host.step(on: &console) else { panic("shell exit ignored") }
        }

        if self != .limit && self != .stopRecovery && self != .exit {
            let next = idle(&host, on: &console)
            console.drain()
            if self != .partial && self != .blocked {
                let expected = holder + (self == .failure ? 2 : 1)
                guard DomainRegistry.newHolder() == .domain(expected) else { panic("wrong shell launch count") }
                guard KernelHoldings.now == before else { panic("shell effect changed live holdings") }
            }
            guard first.child == nil, KernelHeap.boxIdentifiersInUse == identifiers else {
                panic("foreground child retained")
            }
            submit(self == .noLaunch ? "help\r" : "version\r", to: next)
            _ = idle(&host, on: &console)
        }
        host.stop(on: &console)
        guard lives.current == nil, first.phase == .ended else { panic("shell still admitted after stop") }
        if self == .stopRecovery {
            guard supervisor.endedLifeCount == 2, supervisor.recentEndings.last?.isStop == true else {
                panic("shell restarted after stop")
            }
        }
    }

    private func idle(_ host: inout ShellHost, on console: inout BootSession) -> ShellEndpoint {
        let start = InterruptPath.tickCount
        while InterruptPath.tickCount &- start < BootTicks.ticksPerSecond {
            guard host.step(on: &console), let endpoint = host.lives.current else {
                if self == .unlisted { panic("unlisted launch was not refused") }
                if self == .malformed { panic("malformed launch was not refused") }
                panic("shell probe lost its live peer")
            }
            if endpoint.phase == .idle && endpoint.isLive { return endpoint }
            Scheduler.sleep(ticks: 1)
        }
        panic("no shell batch boundary")
    }

    private func wait(_ reason: StaticString, until ready: () -> Bool) {
        let start = InterruptPath.tickCount
        while !ready() {
            if InterruptPath.tickCount &- start >= BootTicks.ticksPerSecond { panic(reason) }
            Scheduler.sleep(ticks: 1)
        }
    }

    private func bytes(_ text: String) -> ShellBytes {
        var batch = ShellBytes()
        for byte in text.utf8 {
            guard batch.append(byte) else { panic("oversized shell probe") }
        }
        return batch
    }

    private func submit(_ text: String, to endpoint: ShellEndpoint) {
        guard endpoint.submit(bytes(text)) else { panic("shell rejected input") }
    }

    private func submit(_ probe: ShellProbe, to endpoint: ShellEndpoint) {
        var batch = ShellBytes()
        _ = batch.append(probe.rawValue)
        if probe == .fault {
            for byte in "shutdown\r".utf8 { _ = batch.append(byte) }
        }
        guard endpoint.submit(batch) else { panic("shell rejected probe") }
    }

    private func fault(_ endpoint: ShellEndpoint, in lives: ShellLives) {
        submit(.fault, to: endpoint)
        wait("no shell replacement") { lives.current !== endpoint }
    }

    private func receive(from endpoint: ShellEndpoint) -> ShellOutput {
        let start = InterruptPath.tickCount
        while InterruptPath.tickCount &- start < BootTicks.ticksPerSecond {
            if let message = endpoint.next() { return message }
            Scheduler.sleep(ticks: 1)
        }
        panic("shell peer did not reply")
    }

    /// Keep the receiver until after join, independently of the supervisor's usual revocation.
    private func checkBufferedRequest() {
        let endpoint = ShellEndpoint(rights: rights)
        let domain = TypedDomain(name: ExercisedShell.name)
        domain.start(ExercisedShell.self, granting: endpoint.grant(to: domain))
        guard case .ready = receive(from: endpoint), case .prompt = receive(from: endpoint),
            case .batchComplete = receive(from: endpoint)
        else { panic("invalid peer greeting") }
        endpoint.phase = .idle
        submit(.fault, to: endpoint)
        wait("old sender still open") { !endpoint.isLive }
        guard domain.join().isFaultInCode else { panic("old peer did not fault") }
        guard endpoint.next() == nil else { panic("dispatched stale shell request") }
        guard case .request(.powerOff) = endpoint.output?.receiveWithoutWaiting() else {
            panic("no buffered shutdown to reject")
        }
        endpoint.end()
    }

    /// Pause the sole reader until the writer blocks, then let the supervisor revoke the grant.
    private func stopWriter(_ endpoint: ShellEndpoint, in lives: ShellLives, on console: inout BootSession) {
        submit(.flood, to: endpoint)
        let request = receive(from: endpoint)
        guard case .request(.launch(let launch)) = request, case .started(let program) = endpoint.start(launch) else {
            panic("cannot start foreground writer")
        }
        let child = program.child
        wait("writer never blocked") { child.isWriting }
        guard endpoint.send(.completion(.failed)) else { panic("cannot trigger shell fault") }
        wait("writer owner did not change") { lives.current !== endpoint }
        guard child.wasWritingWhenStopped else { panic("shell left blocked writer running") }
        wait("writer still blocked after stop") { child.endTick != nil }
        guard case .failed = program.finish(on: &console), endpoint.child == nil else {
            panic("writer escaped old grant")
        }
    }
}
