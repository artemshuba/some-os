#if SELFTEST_DOMAIN_STOPS
    import Drivers
    import Greeter
    import Support
    import someOS

    /// A domain stopped inside a kernel entry, the one place where an entry waits: a write to a console
    /// channel that is full and that nobody reads.
    ///
    /// - Context: Thread, after `Scheduler.start()`.
    enum FullConsoleStop {
        /// How many ticks the domain gets to reach its wait, and then to leave it.
        private static let settlingTicks: UInt64 = 5

        private static let notWaitingReason: StaticString = "a domain did not wait in a full console"
        private static let notStoppedReason: StaticString = "a domain stopped in a full console did not end"

        /// Stops the greeter in its write, and writes the line that says it ended.
        static func run(writingTo console: inout Drivers.Console) {
            let channel = ConsoleChannel(name: Greeter.name)
            let greeter = TypedDomain(name: Greeter.name)
            let capability = DomainServices.mintConsole(writingTo: channel, heldBy: greeter.holder)
            let byte = [UInt8(ascii: ".")]

            while channel.write(byte.span, stoppingWhen: { true }) > 0 {}

            greeter.start(Greeter.self, granting: capability)
            Scheduler.sleep(ticks: settlingTicks)

            // Its arena lasts as long as it lives.
            guard greeter.arena != nil else {
                panic(notWaitingReason)
            }

            greeter.stop()
            Scheduler.sleep(ticks: settlingTicks)

            guard greeter.arena == nil else {
                panic(notStoppedReason)
            }

            _ = greeter.join()

            console.writeDiagnostic(StopSweep.lineStart)
            console.write("a domain waiting in a full console ended\n")
        }
    }
#endif
