import Arch
import Drivers
import Shell
import SiteFormat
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

        // The web server reads what was published in the store, and can change nothing there.
        let siteRight = SupervisedStoreRight(to: SiteManifest.collection, canWrite: false)
        var dataDisk: DataDisk? = DataDisk.start(machine.dataDisk, serving: [siteRight], writingTo: &port)
        let foundDisk = dataDisk?.summary ?? .absent
        let display = GraphicalOutput.start(machine.gpu, serial: &port)
        var network = NetworkStartup.start(
            network: machine.network, entropy: machine.entropy,
            storage: dataDisk?.mayHoldStore == true ? siteRight : nil, writingTo: &port)

        // Without a network nobody reads the store, and its domains end.
        if network == nil {
            siteRight.end()
        }

        var session = BootSession(
            port, cores: cores, memoryMiB: machine.memoryMiB, input: input, keyboard: keyboard, display: display,
            dataDisk: foundDisk)
        ShellHost.run(Shell.self, rights: .interactive, on: &session)

        // The network ends before the machine: its domains give back what they hold, and the site's port
        // stops answering.
        var console = session.finish()
        let stopped = network?.stop { dataDisk?.abandon() }
        // The supervisors retain channel endpoints and the network port's queue pages until released.
        network = nil
        dataDisk?.stop(writingTo: &console)
        dataDisk = nil
        if let stopped {
            stopped.report(from: before, writingTo: &console)
        }
        powerOff()
    }
}
