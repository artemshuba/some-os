import Arch
import Shell
import ShellSession
import Support
import someOS

/// The host checks the entire transcript. Drive the timing-sensitive turns on the boot thread.
enum ShellCheck {
    case unlisted, malformed, noLaunch, noSummary, noPower
    case failure, busy, pair, partial, blocked, filled, asked, limit, stopRecovery, exit

    /// Only for a machine with memory for every thread stack.
    case capacity

    /// The memory of a machine where stacks run out before page frames: 512 MiB back them all.
    static let capacityMemoryMiB: UInt64 = 700

    /// How many boxes the session starts before the check's last command, where the check counts them.
    private var launchCount: UInt32 {
        switch self {
        case .failure, .busy, .pair: 1
        case .filled: 2
        default: 0
        }
    }

    private var rights: ShellRights {
        var catalog = [ShellProgram.version]
        if self == .failure { catalog.append(.exhaustion) }
        if self == .blocked { catalog.append(.flooder) }
        if self == .filled { catalog.append(.reader) }
        if self == .asked { catalog += [.greet, .count] }

        // Listed, but no launch of it is granted: a request may name it only after a command that is.
        if self == .unlisted { catalog.append(.count) }

        return ShellRights(
            summary: self != .noSummary, catalog: catalog,
            launches: self == .noLaunch ? [] : catalog.map { $0.program }.filter { self != .unlisted || $0 != .count },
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
        case .busy: askTwice(first, on: &console)
        case .pair: submit(.pair, to: first)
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
        case .filled:
            fillBothStreams(&host, on: &console)
        case .asked:
            stopReader(first, of: &host, on: &console)
        case .capacity:
            runOutOfStacks(&host, on: &console)
        case .limit:
            let start = InterruptPath.tickCount
            for _ in 0...Supervisor.restartLimit {
                fault(idle(&host, on: &console), in: lives)
            }
            guard supervisor.gaveUp, supervisor.endedLifeCount == Supervisor.restartLimit + 1,
                InterruptPath.tickCount &- start < Supervisor.restartWindowTicks, !host.advance(on: &console)
            else { panic("shell restart budget not enforced") }
        case .stopRecovery:
            fault(first, in: lives)
            guard lives.current?.phase == .starting else { panic("missed shell recovery") }
        case .exit:
            submit(.exit, to: first)
            wait("shell did not exit") { lives.current == nil }
            guard !host.advance(on: &console) else { panic("shell exit ignored") }
        }

        if self != .limit && self != .stopRecovery && self != .exit {
            let next = idle(&host, on: &console)
            console.drain()
            if self != .partial && self != .blocked && self != .asked && self != .capacity {
                let expected = holder + launchCount + 1
                guard DomainRegistry.newHolder() == .domain(expected) else { panic("wrong shell launch count") }
                guard KernelHoldings.now == before else { panic("shell effect changed live holdings") }
            }
            guard first.programs.isEmpty, KernelHeap.boxIdentifiersInUse == identifiers else {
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
            guard host.advance(on: &console), let endpoint = host.lives.current else {
                if self == .unlisted { panic("unlisted launch was not refused") }
                if self == .malformed { panic("malformed launch was not refused") }
                panic("shell probe lost its live peer")
            }
            if endpoint.phase == .idle && endpoint.isLive { return endpoint }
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

    /// Serves two requests of one batch by hand. The second one comes while the first one's program still
    /// waits to be joined, and so does a Ctrl+C, which is too late to change how it ended. Both are answered
    /// before the peer runs again, which has room for one answer only.
    private func askTwice(_ endpoint: ShellEndpoint, on console: inout BootSession) {
        submit(.pair, to: endpoint)
        guard case .request(.launch(let launch)) = receive(from: endpoint),
            case .started(var program) = endpoint.start(launch)
        else { panic("cannot start the first of two programs") }
        let child = program.boxes[0]
        wait("program of the first request did not end") { child.endTick != nil }

        guard case .request(.launch(let second)) = receive(from: endpoint),
            case .refused(.refused, stage: nil) = endpoint.start(second)
        else { panic("second launch was not refused") }

        program.cancel(on: &console)
        let outcome = program.finish(on: &console)
        guard case .exited(status: 0) = outcome.reply, endpoint.programs.isEmpty else {
            panic("a late interrupt changed an ending")
        }

        endpoint.answer(.completion(outcome.reply))
        endpoint.answer(.completion(.refused))
        guard endpoint.next() == nil else { panic("served a peer that owes a read") }
    }

    /// Leaves a program waiting with both of its streams full, then shows everything it wrote, or stops it
    /// there and shows what it had written.
    private func fillBothStreams(_ host: inout ShellHost, on console: inout BootSession) {
        for isStopped in [false, true] {
            let endpoint = idle(&host, on: &console)
            submit(.fill, to: endpoint)
            guard case .request(.launch(let launch)) = receive(from: endpoint),
                case .started(var program) = endpoint.start(launch)
            else { panic("cannot start a program with two streams") }
            let child = program.boxes[0]
            wait("program never filled its streams") { child.isWriting }

            if isStopped { program.cancel(on: &console) }
            let reply = program.finish(on: &console).reply

            switch reply {
            case .exited(status: 0) where !isStopped: break
            case .cancelled where isStopped: break
            default: panic("wrong ending with both streams full")
            }
            endpoint.answer(.completion(reply))
        }
    }

    /// Let the shell fail while its program waits for an answer. The host itself must stop the program,
    /// throw away what was typed for both and greet the next life.
    /// The program that asks hands its question on to a second one, so that both wait to read: one for what
    /// is typed, the other for the next line from the first.
    private func stopReader(_ endpoint: ShellEndpoint, of host: inout ShellHost, on console: inout BootSession) {
        submit(.ask, to: endpoint)
        let start = InterruptPath.tickCount
        while endpoint.programs.count != 2 || !endpoint.programs.allSatisfy({ $0.isReading }) {
            guard InterruptPath.tickCount &- start < BootTicks.ticksPerSecond, host.advance(on: &console) else {
                panic("programs never both waited")
            }
        }
        let children = endpoint.programs
        guard endpoint.send(.completion(.faulted)) else { panic("cannot trigger shell fault") }
        let lives = host.lives
        wait("reader owner did not change") { lives.current !== endpoint }
        wait("reader still blocked after stop") { children.allSatisfy { $0.endTick != nil } }
        guard idle(&host, on: &console) !== endpoint else { panic("failed shell still serves") }
    }

    /// Launch with no stack free, then again with one returned. The first refusal may grow a kernel table,
    /// which stays for later use. The two after it must take nothing at all, though what the kernel kept
    /// anyway may have moved in its heap.
    private func runOutOfStacks(_ host: inout ShellHost, on console: inout BootSession) {
        var held = HeldStacks()
        for round in 0..<3 {
            held.takeAll()
            let endpoint = idle(&host, on: &console)
            console.drain()
            let before = KernelHoldings.now
            let identifiers = KernelHeap.boxIdentifiersInUse
            guard before.threadStacksInUse == ThreadStackRegion.maximumSlotCount else {
                panic("session ran out of frames before stacks")
            }
            submit(.starve, to: endpoint)
            _ = idle(&host, on: &console)
            console.drain()
            let after = KernelHoldings.now
            guard endpoint.programs.isEmpty, KernelHeap.boxIdentifiersInUse == identifiers else {
                panic("a launch without a stack kept a box")
            }
            guard after.holdsTheSame(as: before) || (round == 0 && after.differsOnlyInHeap(from: before)) else {
                write([before, after], to: &console)
                panic("a launch without a stack kept resources")
            }
            guard held.returnOne() else { panic("no stack to return") }
            startTwoWithOneStack(isFirst: round == 0, on: &console)
            submit("version\r", to: endpoint)
            _ = idle(&host, on: &console)
        }
        held.returnAll()
    }

    /// Starts a group of two with one stack free: the last stage takes it, the first finds none. The box
    /// that got a thread must be stopped before it runs, and the group must give back all it took. The
    /// first attempt may grow a kernel table.
    private func startTwoWithOneStack(isFirst: Bool, on console: inout BootSession) {
        let before = KernelHoldings.now
        let identifiers = KernelHeap.boxIdentifiersInUse
        let hasStoppedEach = stopsEachStageOnOneStack()
        let after = KernelHoldings.now

        guard hasStoppedEach else {
            panic("a stage ran without the others")
        }
        guard KernelHeap.boxIdentifiersInUse == identifiers else { panic("a group without a stack kept a box") }
        guard after == before || (isFirst && after.differsOnlyInHeap(from: before)) else {
            write([before, after], to: &console)
            panic("a group without a stack kept resources")
        }
    }

    /// Writes what each sample holds, one line each: free pages, buffer pages, open slots, thread stacks,
    /// heap bytes in use and the heap's capacity.
    private func write(_ samples: [KernelHoldings], to console: inout BootSession) {
        for sample in samples {
            for count in [
                sample.freePageCount, sample.bufferPagesInUse, sample.openSlotCount,
                sample.threadStacksInUse, sample.heap.bytesInUse, sample.heap.byteCount,
            ] {
                console.write(decimal: count)
                console.write(" ")
            }
            console.write("\n")
        }
        console.drain()
    }

    /// Whether a group of two on one stack ends with the first stage refused and the last one stopped. The
    /// endings are gone on return, so that what the kernel holds can be compared.
    private func stopsEachStageOnOneStack() -> Bool {
        let endings = startGroup(of: [.version, .count])

        guard endings.count == 2, case .threadUnavailable = endings[0], case .stopped = endings[1] else {
            return false
        }

        return true
    }

    /// Starts `grants` as one group, each with its own console streams and no input, and joins it.
    private func startGroup(of grants: [ShellProgram]) -> [DomainEnd] {
        let stages = grants.map { grant in
            guard let words = BoxArguments([grant.entry.name]) else { panic("no words for a stage") }
            let streams = [ConsoleChannel(name: grant.name), ConsoleChannel(name: grant.name)]
            return ProgramGroup.Stage(grant: grant, words: words, capabilities: streams.map { .console($0) })
        }
        return ProgramGroup(starting: stages).join()
    }

    /// Pause the sole reader until the writer blocks, then let the supervisor revoke the grant. A box the
    /// session knows nothing of goes on running.
    private func stopWriter(_ endpoint: ShellEndpoint, in lives: ShellLives, on console: inout BootSession) {
        let bystander = HardwareDomain.start("bystander", running: .spinner, handing: [])
        submit(.flood, to: endpoint)
        let request = receive(from: endpoint)
        guard case .request(.launch(let launch)) = request, case .started(let program) = endpoint.start(launch) else {
            panic("cannot start foreground writer")
        }
        let child = program.boxes[0]
        wait("writer never blocked") { child.isWriting }
        guard endpoint.send(.completion(.faulted)) else { panic("cannot trigger shell fault") }
        wait("writer owner did not change") { lives.current !== endpoint }
        guard child.wasWritingWhenStopped else { panic("shell left blocked writer running") }
        wait("writer still blocked after stop") { child.endTick != nil }
        guard case .cancelled = program.finish(on: &console).reply, endpoint.programs.isEmpty else {
            panic("writer escaped old grant")
        }
        let interruptions = bystander.interruptionCount
        wait("a shell fault held up another box") { bystander.interruptionCount > interruptions }
        bystander.stop()
        guard case .stopped = bystander.join() else { panic("a shell fault ended another box") }
    }
}

/// Commands of the session fixture alone.
extension ShellProgram {
    /// Takes memory until it is stopped for it.
    static var exhaustion: ShellProgram {
        ShellProgram(program: .exhaustion, name: "exhaustion", description: "Fill the memory")
    }

    /// Reads, or fills its streams, as its operand says.
    static var reader: ShellProgram {
        ShellProgram(program: .reader, name: "reader", description: "Say what was read", readsInput: true)
    }

    /// Writes without end.
    static var flooder: ShellProgram {
        ShellProgram(program: .flooder, name: "flooder", description: "Write without end")
    }
}
