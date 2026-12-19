import Arch
import Compositor
import Drivers
import Screen
import Support
import Terminal
import someOS

/// Wait for input that the owner cannot send before readiness.
private enum SilentTerminal: DomainProgram {
    static let name: StaticString = "silent terminal"

    static func run(_ grant: borrowing TerminalGrant) async {
        _ = try? await grant.input.receive()
    }
}

/// Keep the only surface while waiting for a second one. The stream stays open.
private enum StalledCompositor: DomainProgram {
    static let name: StaticString = "stalled compositor"

    static func run(_ grant: borrowing CompositorGrant) async {
        guard let surface = try? await grant.surfaces.receive() else { return }
        guard let _ = try? await grant.surfaces.receive() else { return }
        try? await grant.shown.send(surface)
    }
}

/// One firmware boot, with the same device ports reused across independent sessions.
enum SystemProfile {
    private enum Scenario { case normal, refused, silent, pressure, stalled, cancelled }

    static func run(on machine: consuming DiscoveredMachine, cores: Int) -> Never {
        // Each typed domain has a kernel stack and a separate stack for its own code.
        // Add two watch threads and one foreground child. Returned slots stay mapped.
        let initial = KernelHoldings.now
        warmStacks(4 * 2 + 2 + 1)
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
        let scenarios: [Scenario] = [.normal, .refused, .silent, .pressure, .stalled, .cancelled, .normal]
        for scenario in scenarios {
            serial = run(
                scenario, over: keyboard, display: display, cores: cores, memoryMiB: machine.memoryMiB,
                serial: serial)
            if scenario != .cancelled {
                // The byte queued behind shutdown must still be in the UART.
                guard serial.receive() == 0x21 else { panic("input consumed after shutdown") }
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
        if scenario != .cancelled { ProductBoot.run(&session) }
        return session.finish()
    }
}
