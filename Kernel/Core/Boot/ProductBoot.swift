#if EFI_KERNEL
    import Arch
    import Drivers
    import Support
    import Terminal
    import someOS

    /// The persistent boot thread. Runs after both timers and the scheduler are live.
    enum ProductBoot {
        /// Check a bounded batch per tick. The scheduler releases the kernel lock while idle.
        private static let bytesPerTick = 64

        /// The boot console remains owned by this thread for the life of the system.
        static func run(
            writingTo port: consuming Drivers.Console, cores: Int, memoryMiB: UInt64, keyboard: KeyboardInput?,
            gpu: consuming VirtioDomainDevice?
        ) -> Never {
            var port = port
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
            var console = BootSession(port, cores: cores, memoryMiB: memoryMiB, keyboard: input, gpu: gpu)
            console.summary()
            console.write("Type help for commands.\n")
            prompt(to: &console)
            console.flush()
            var line = ConsoleLine()
            // Alternate the preferred source so neither can monopolize a tick.
            var preferKeyboard = true
            while true {
                for _ in 0..<bytesPerTick {
                    let next =
                        preferKeyboard
                        ? keyboard?.receive() ?? console.receive() : console.receive() ?? keyboard?.receive()
                    guard let byte = next else { break }
                    preferKeyboard.toggle()

                    switch line.receive(byte) {
                    case .ignore: continue
                    case .echo: console.write(byte)
                    case .erase: console.write("\u{8} \u{8}")
                    case let command:
                        console.write("\n")
                        execute(command, on: &console)
                        prompt(to: &console)
                    }

                    // Bound the number of prompt transitions queued in a single tick.
                    if console.needsFlush { break }
                }
                console.flush()
                Scheduler.sleep(ticks: 1)
            }
        }

        /// A command never gets the raw disk or a reference to the loader.
        private static func execute(_ command: ConsoleLine.Action, on console: inout BootSession) {
            switch command {
            case .about: console.summary()
            case .version: version(to: &console)
            case .help:
                console.write(
                    "help      List commands\nabout     Show system information\nversion   Show system version\nshutdown  Power off\n"
                )
            case .shutdown:
                console.write("Powering off\n")
                Machine.powerOff()
            case .unknown: console.write("Unknown command. Type help for commands.\n")
            case .tooLong: console.write("Command too long.\n")
            case .empty: break
            case .ignore, .echo, .erase: preconditionFailure("only complete lines are commands")
            }
        }

        /// The boot banner and version command use the same text.
        private static func version(to console: inout BootSession) {
            console.write(SystemIdentity.name)
            console.write(" ")
            console.write(SystemIdentity.version)
            console.write("\n")
        }

        /// One prompt for each input line.
        private static func prompt(to console: inout BootSession) {
            console.begin(.prompt)
            console.write(SystemIdentity.name)
            console.write("> ")
            console.begin(.output)
        }
    }
#endif
