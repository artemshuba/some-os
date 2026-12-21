import Arch
import Compositor
import Drivers
import Screen
import Shell
import ShellSyntax
import Support
import Terminal
import someOS

/// One firmware boot, with the same device ports reused across independent sessions.
enum SystemProfile {
    private enum Scenario: Equatable {
        case interactive, normal, refused, silent, pressure, stalled, recovery, unready, earlyFault
        case shell(ShellCheck)
    }

    /// The sessions of the ordinary machine, in order.
    private static let scenarios: [Scenario] = [
        .interactive, .normal, .refused, .silent, .pressure, .stalled, .recovery,
        .shell(.unlisted), .shell(.malformed), .shell(.noLaunch), .shell(.noSummary), .shell(.noPower),
        .shell(.failure), .shell(.busy), .shell(.pair), .shell(.partial), .shell(.blocked), .shell(.filled),
        .shell(.asked), .shell(.limit), .shell(.stopRecovery), .shell(.exit), .earlyFault, .normal, .unready,
    ]

    static func run(on machine: consuming DiscoveredMachine, cores: Int) -> Never {
        // Each typed domain has a kernel stack and a separate stack for its own code.
        // Add three watch threads, a foreground child for every command a line may join, and the box beside
        // one in one of the shell checks.
        // Returned slots stay mapped.
        let initial = KernelHoldings.now
        let hasRoomForStacks = machine.memoryMiB >= ShellCheck.capacityMemoryMiB
        if hasRoomForStacks {
            var stacks = HeldStacks()
            stacks.takeAll()
            stacks.returnAll()
        } else {
            warmStacks(5 * 2 + 3 + CommandLimits.stageCount + 1)
        }
        let cold = KernelHoldings.now
        guard initial.threadStacksInUse == cold.threadStacksInUse else { panic("stack warmup failed") }
        let identifiers = KernelHeap.boxIdentifiersInUse
        var serial = exercise(machine, cores: cores)
        let after = KernelHoldings.now
        // Adopted IRQ lines and reusable heap regions outlive the two ports.
        let growth = after.heap.byteCount - cold.heap.byteCount
        guard after.bufferPagesInUse == cold.bufferPagesInUse, after.openSlotCount == cold.openSlotCount,
            after.threadStacksInUse == cold.threadStacksInUse, KernelHeap.boxIdentifiersInUse == identifiers,
            (cold.freePageCount - after.freePageCount) * Int(PageGeometry.pageByteCount) == growth,
            DomainRegistry.everyLineIsAtRest
        else {
            serial.writeDiagnostic("session cold holdings differ\n")
            report(cold, after, to: &serial)
            powerOff()
        }
        serial.writeDiagnostic("session released, reusable stack pages ")
        serial.write(decimal: initial.freePageCount - cold.freePageCount)
        serial.write(", heap capacity growth ")
        serial.write(decimal: growth)
        serial.write(", live growth ")
        serial.write(decimal: after.heap.bytesInUse - cold.heap.bytesInUse)
        serial.write("\n")
        powerOff()
    }

    private static func warmStacks(_ count: Int) {
        guard count > 0 else { return }
        guard let stack = try? KernelHeap.makeThreadStack() else { panic("cannot warm session stacks") }
        warmStacks(count - 1)
        KernelHeap.returnThreadStack(stack)
    }

    private static func report(_ before: KernelHoldings, _ after: KernelHoldings, to serial: inout Drivers.Console) {
        serial.writeDiagnostic("session holdings changed, free/buffers/slots/stacks/live/capacity\n")
        for sample in [before, after] {
            for count in [
                sample.freePageCount, sample.bufferPagesInUse, sample.openSlotCount,
                sample.threadStacksInUse, sample.heap.bytesInUse, sample.heap.byteCount,
            ] {
                serial.write(decimal: count)
                serial.write(" ")
            }
            serial.write("\n")
        }
    }

    private static func exercise(_ machine: consuming DiscoveredMachine, cores: Int) -> Drivers.Console {
        guard let input = machine.keyboard, let gpu = machine.gpu else { panic("missing session devices") }
        let keyboard = VirtioPort(input)
        let display = VirtioPort(gpu)
        var serial = machine.console
        let identifiers = KernelHeap.boxIdentifiersInUse
        var warm: KernelHoldings?
        let scenarios: [Scenario] =
            machine.memoryMiB >= ShellCheck.capacityMemoryMiB ? [.shell(.capacity)] : Self.scenarios
        for scenario in scenarios {
            serial = run(
                scenario, over: keyboard, display: display, cores: cores, memoryMiB: machine.memoryMiB,
                serial: serial)
            // The next session reuses the serial port. Discard any undelivered suffix of the host paste.
            for _ in 0..<64 {
                if serial.receive() == nil { break }
            }
            let after = KernelHoldings.now
            guard keyboard.isQuiet, display.isQuiet, DomainRegistry.everyLineIsAtRest,
                KernelHeap.boxIdentifiersInUse == identifiers
            else {
                serial.writeDiagnostic("session device or child still live\n")
                powerOff()
            }
            if let warm, after != warm {
                report(warm, after, to: &serial)
                powerOff()
            }
            warm = after
            serial.writeDiagnostic("session stopped\n")
        }
        return serial
    }

    /// Programs that read, compute, write without end or write more than a line, beside the shipped ones.
    private static var interactiveCatalog: [ShellProgram] {
        ShellProgram.shipped + [
            .reader, ShellProgram(program: .spinner, name: "spinner", description: "Compute without end"), .flooder,
            ShellProgram(program: .objects, name: "objects", description: "Make and drop objects"),
        ]
    }

    /// What each kind of session may run.
    private static func catalog(for scenario: Scenario) -> [ShellProgram] {
        switch scenario {
        case .interactive: interactiveCatalog
        case .recovery: ShellProgram.shipped + [.exhaustion]
        default: [.version]
        }
    }

    private static func run(
        _ scenario: Scenario, over input: VirtioPort, display: VirtioPort, cores: Int, memoryMiB: UInt64,
        serial: consuming Drivers.Console
    ) -> Drivers.Console {
        let keyboard = KeyboardInput(over: input)
        guard case .ready = keyboard.waitUntilReady() else { panic("session keyboard failed") }
        let output: GraphicalOutput?
        let start = InterruptPath.tickCount
        switch scenario {
        case .silent:
            output = GraphicalOutput.start(
                over: display, using: Compositor.self, terminal: SilentTerminal.self, serial: &serial)
            guard InterruptPath.tickCount &- start >= BootTicks.ticksPerSecond else {
                panic("session skipped readiness deadline")
            }
        case .stalled:
            output = GraphicalOutput.start(
                over: display, using: StalledCompositor.self, terminal: Terminal.self, serial: &serial)
        default:
            output = GraphicalOutput.start(
                over: display, using: Compositor.self, terminal: Terminal.self, serial: &serial,
                terminalPages: scenario == .refused ? 0 : ScreenMode.maximumPages,
                capacity: scenario == .pressure ? 1 : 128)
        }
        if scenario == .refused || scenario == .silent {
            guard output == nil else { panic("session accepted unready terminal") }
            guard display.isQuiet, !input.isQuiet else {
                serial.writeDiagnostic("session rollback missed a device\n")
                powerOff()
            }
        }
        var session = BootSession(
            serial, cores: cores, memoryMiB: memoryMiB, input: .ready, keyboard: consume keyboard, display: output)
        let catalog = Self.catalog(for: scenario)
        let rights = ShellRights(
            summary: true, catalog: catalog, launches: catalog.map { $0.program }, powerOff: true)
        if case .shell(let check) = scenario {
            check.run(on: &session)
        } else if scenario == .earlyFault {
            var host = ShellHost(FaultBeforeReady.self, rights: rights)
            let supervisor = host.supervisor
            let start = InterruptPath.tickCount
            while supervisor.endedLifeCount == 0 {
                guard InterruptPath.tickCount &- start < BootTicks.ticksPerSecond else {
                    panic("missing startup fault")
                }
                Scheduler.sleep(ticks: 1)
            }
            guard !host.advance(on: &session) else { panic("accepted failed start") }
            host.stop(on: &session)
            guard supervisor.endedLifeCount == 1, supervisor.recentEndings.first?.isFaultInCode == true else {
                panic("restarted before shell readiness")
            }
        } else if scenario == .unready {
            let began = InterruptPath.tickCount
            ShellHost.run(SilentShell.self, rights: rights, on: &session)
            guard InterruptPath.tickCount &- began >= BootTicks.ticksPerSecond else {
                panic("shell readiness deadline skipped")
            }
        } else if scenario == .recovery {
            ShellHost.run(ExercisedShell.self, rights: rights, on: &session)
        } else {
            ShellHost.run(Shell.self, rights: rights, on: &session)
        }
        return session.finish()
    }
}
