import Arch
import Drivers
import Shell
import Support
import Terminal

/// Both firmware images offer the same console and foreground program.
enum SystemProfile {
    /// Starts optional input and output in order. Serial stays available throughout startup.
    /// - Context: The boot thread after all started cores have ticked.
    static func run(on machine: consuming DiscoveredMachine, cores: Int) -> Never {
        let before = KernelHoldings.now
        var port = machine.console
        port.writeDiagnostic("scheduler online\n")
        var keyboard: KeyboardInput?
        let input: BootInfo.Keyboard
        if let device = machine.keyboard {
            if let source = try? VirtioPort(opening: device) {
                let reader = KeyboardInput(over: source)
                input = reader.waitUntilReady()
                if case .failed = input {
                    reader.join()
                } else {
                    keyboard = consume reader
                }
            } else {
                input = .failed
            }
            switch input {
            case .ready: port.writeDiagnostic("keyboard online\n")
            case .timeout: port.writeDiagnostic("keyboard timeout\n")
            case .failed: port.writeDiagnostic("keyboard unavailable\n")
            case .absent: break
            }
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

        let site = SiteStorage()
        let programsRight = InstalledPrograms.makeRight()
        var dataDisk: DataDisk? = DataDisk.start(
            machine.dataDisk, serving: site.rights + [programsRight], writingTo: &port)
        let foundDisk = dataDisk?.summary ?? .absent
        var programs = dataDisk?.isServing == true ? InstalledPrograms(reading: programsRight) : nil
        let display = GraphicalOutput.start(machine.gpu, serial: &port)
        var network = NetworkStartup.start(
            network: machine.network, entropy: machine.entropy,
            storage: dataDisk?.mayHoldStore == true ? site : nil, writingTo: &port)

        // Without a network nobody uses the site. The store's domains go on for the programs.
        if network == nil {
            site.end()
        }

        var session = BootSession(
            port, cores: cores, memoryMiB: machine.memoryMiB, input: input, keyboard: keyboard, display: display,
            dataDisk: foundDisk)
        ShellHost.run(Shell.self, rights: .interactive, findingProgramsIn: programs?.source, on: &session)

        // The services end before the machine: their domains give back what they hold, and the site's port stops
        // answering. First those that hold a right to the store, then the store. All of them have the same time to
        // wait for a disk that does not answer.
        var console = session.finish()
        let limit = InterruptPath.tickCount + DataDisk.limitTicks
        let networkEnd = network?.stop(untilTick: limit) { dataDisk?.abandon(writingTo: &console) }
        programs?.stop(untilTick: limit) { dataDisk?.abandon(writingTo: &console) }
        let diskEnd = dataDisk?.stop(untilTick: limit, writingTo: &console)

        // The supervisors retain channel endpoints, and the two ports their queues' pages, until released.
        network = nil
        programs = nil
        dataDisk = nil
        diskEnd?.report(from: before, writingTo: &console)
        networkEnd?.report(from: before, writingTo: &console)
        powerOff()
    }
}
