import Arch
import Support
import Terminal
import someOS

/// The persistent boot thread. Runs after both timers and the scheduler are live.
enum ProductBoot {
    /// Check a bounded batch per tick. The scheduler releases the kernel lock while idle.
    private static let bytesPerTick = 64

    /// Return on the first shutdown, without reading another byte or printing a prompt.
    static func run(_ console: inout BootSession) {
        console.summary()
        console.write("Type help for commands.\n")
        prompt(to: &console)
        console.flush()
        var line = ConsoleLine()
        // Alternate the preferred source so neither can monopolize a tick.
        var preferKeyboard = true
        while true {
            for _ in 0..<bytesPerTick {
                guard let byte = console.receive(preferKeyboard: preferKeyboard) else { break }
                preferKeyboard.toggle()

                switch line.receive(byte) {
                case .ignore: continue
                case .echo: console.write(byte)
                case .erase: console.write("\u{8} \u{8}")
                case let command:
                    console.write("\n")
                    if case .shutdown = command {
                        console.write("Powering off\n")
                        return
                    }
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
        case .version: ForegroundProgram.run(.version, named: "version", on: &console)
        case .help:
            console.write(
                "help      List commands\nabout     Show system information\nversion   Show system version\nshutdown  Power off\n"
            )
        case .unknown: console.write("Unknown command. Type help for commands.\n")
        case .tooLong: console.write("Command too long.\n")
        case .empty: break
        case .ignore, .echo, .erase, .shutdown: preconditionFailure("unexpected console action")
        }
    }

    /// One prompt for each input line.
    private static func prompt(to console: inout BootSession) {
        console.begin(.prompt)
        console.write(SystemIdentity.name)
        console.write("> ")
        console.begin(.output)
    }
}
