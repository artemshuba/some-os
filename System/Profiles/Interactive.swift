import Drivers
import Support
import Terminal

/// Both firmware images offer the same console and foreground program.
enum SystemProfile {
    /// Starts optional input and output in order. Serial stays available throughout startup.
    /// - Context: The boot thread after all started cores have ticked.
    static func run(on machine: consuming DiscoveredMachine, cores: Int) -> Never {
        var port = machine.console
        let keyboard = KeyboardInput(machine.keyboard)
        port.writeDiagnostic("scheduler online\n")
        let input: BootInfo.Keyboard
        if let keyboard {
            let ready = keyboard.waitUntilReady()
            input = ready ? .ready : .timeout
            port.writeDiagnostic(ready ? "keyboard online\n" : "keyboard timeout\n")
        } else {
            input = .absent
        }
        #if EFI_TEST
            for beat in 1...3 {
                Scheduler.sleep(ticks: BootTicks.ticksPerSecond)
                port.writeDiagnostic("heartbeat ")
                port.write(decimal: beat)
                port.write("\n")
            }
        #endif

        let display = GraphicalOutput.start(machine.gpu, serial: &port)
        let session = BootSession(port, cores: cores, memoryMiB: machine.memoryMiB, keyboard: input, display: display)
        ProductBoot.run(session, keyboard: keyboard)
    }
}
