#if SELFTEST_DOMAIN_STOPS
    import Drivers
    import Support

    /// The proof that a typed domain may be ended anywhere: sweeps that stop or fault one at each of its
    /// kernel entries in turn, and stop it at each of its waits (``StopSweep``), and a stop of one that waits
    /// inside an entry.
    ///
    /// Only the self-test of stops runs it, in place of the boot's other demonstrations.
    ///
    /// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
    enum DomainStopsDemonstration {
        /// Runs the sweeps, the device's over `entropy`, and writes how many faults of the CPU the domains
        /// took, for the check of the exception log.
        static func run(over entropy: consuming VirtioDomainDevice, writingTo console: inout Console) {
            let device = DeviceStops(port: VirtioPort(entropy))
            var faultCount = 0

            let sweeps = [
                StopSweep(
                    name: "filler stopped at each kernel entry", ending: .stopAfterEntry,
                    runDomains: BufferStops.runStoppingFiller),
                StopSweep(
                    name: "filler stopped at each wait", ending: .stopWaiting, runDomains: BufferStops.runStoppingFiller
                ),
                StopSweep(
                    name: "checker stopped at each kernel entry", ending: .stopAfterEntry,
                    runDomains: BufferStops.runStoppingChecker),
                StopSweep(
                    name: "checker stopped at each wait", ending: .stopWaiting,
                    runDomains: BufferStops.runStoppingChecker),
                StopSweep(
                    name: "ping stopped at each kernel entry", ending: .stopAfterEntry,
                    runDomains: ChannelStops.runStoppingPing),
                StopSweep(
                    name: "ping stopped at each wait", ending: .stopWaiting, runDomains: ChannelStops.runStoppingPing),
                StopSweep(
                    name: "pong stopped at each kernel entry", ending: .stopAfterEntry,
                    runDomains: ChannelStops.runStoppingPong),
                StopSweep(
                    name: "pong stopped at each wait", ending: .stopWaiting, runDomains: ChannelStops.runStoppingPong),
                StopSweep(
                    name: "sleeper stopped at each kernel entry", ending: .stopAfterEntry,
                    runDomains: DeadlineStops.run),
                StopSweep(
                    name: "sleeper stopped at each wait", ending: .stopWaiting, runDomains: DeadlineStops.run),
                StopSweep(
                    name: "entropy stopped at each kernel entry", ending: .stopAfterEntry, runDomains: device.run),
                StopSweep(
                    name: "entropy stopped at each wait", ending: .stopWaiting, runDomains: device.run),
                StopSweep(
                    name: "counter faulted at each kernel entry", ending: .faultAfterEntry,
                    runDomains: RestartStops.runRestarting),
                StopSweep(
                    name: "counter asked to stop and faulted at each kernel entry", ending: .faultAfterEntry,
                    runDomains: RestartStops.runAskingToStop),
                StopSweep(
                    name: "counter asked to stop at each wait", ending: .stopWaiting,
                    runDomains: RestartStops.runAskingToStop),
            ]

            for sweep in sweeps {
                faultCount += sweep.run(writingTo: &console)
            }

            FullConsoleStop.run(writingTo: &console)

            // Part of the boot-test interface: `test-domain-stops` reads the number from this line.
            console.writeDiagnostic(StopSweep.lineStart)
            console.write("faults contained: ")
            console.write(decimal: faultCount)
            console.write("\n")
        }
    }
#endif
