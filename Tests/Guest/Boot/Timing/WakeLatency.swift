#if SELFTEST_WAKE_LATENCY
    import Arch
    import Drivers
    import Support
    import WakeLoad
    import _Concurrency

    /// A kernel task sleeps on the virtual counter. The boot thread waits for all its samples
    /// before writing to the serial port, so formatting and I/O cannot delay the next wake.
    ///
    /// - Context: The boot thread after the executor and the secondary cores have started.
    enum WakeLatency {
        /// One request and the first counter read after resumption, in guest counter units.
        private struct Reading {
            let milliseconds: Int64
            let start: UInt64
            let resumed: UInt64
            let ticks: UInt64
            let interrupts: UInt64
        }

        /// Only the executor task writes readings. The boot thread reads them after the signal.
        /// Both threads hold the kernel lock during each access.
        private final class Trace: @unchecked Sendable {
            let done = Event()
            var readings: [Reading] = []
        }

        /// The two requests straddle the nominal 10 ms tick.
        private static let shortDelay: Int64 = 5
        private static let longDelay: Int64 = 15

        /// Warm the executor and driver before retaining one hundred pairs per boot.
        private static let warmupPairs = 4
        private static let measuredPairs = 100

        /// Run exactly one configuration per boot and release all test resources before success.
        static func run(on machine: consuming DiscoveredMachine, cores: Int) -> Never {
            let before = KernelHoldings.now
            let sleepers = KernelClock.sleeperCount
            let trace = Trace()
            let arguments = readDeviceTree().bootArguments
            let mode: StaticString

            if arguments?.isString("wake=idle") == true {
                mode = "idle"
                measure(trace)
            } else if arguments?.isString("wake=io") == true {
                mode = "io"
                measure(trace, over: machine.entropy)
            } else {
                panic("unknown wake workload")
            }

            let after = KernelHoldings.now

            guard after.openSlotCount == before.openSlotCount, after.bufferPagesInUse == before.bufferPagesInUse,
                after.threadStacksInUse == before.threadStacksInUse, DomainRegistry.everyLineIsAtRest,
                KernelClock.sleeperCount == sleepers
            else {
                panic("wake workload kept resources")
            }

            write(trace, mode: mode, cores: cores, to: &machine.console)
            endBoot(writingTo: machine.console)
        }

        private static func measure(_ trace: Trace, over device: consuming VirtioDomainDevice) {
            let port = VirtioPort(device)
            let driver = TypedDomain(name: WakeLoad.name)
            let account = PageAccount(pageLimit: 1)
            driver.start(
                WakeLoad.self,
                granting: WakeLoad.Grant(
                    device: DomainServices.mintVirtio(over: port, heldBy: driver.holder),
                    allowance: DomainServices.mintAllowance(over: account, heldBy: driver.holder)))
            measure(trace)
            driver.stop()

            guard case .stopped = driver.join(), port.isQuiet, account.pagesInUse == 0 else {
                panic("wake load stopped early or failed to reset")
            }
        }

        private static func measure(_ trace: Trace) {
            trace.readings.reserveCapacity(measuredPairs * 2)

            Task {
                for _ in 0..<warmupPairs {
                    _ = await sleep(milliseconds: shortDelay)
                    _ = await sleep(milliseconds: longDelay)
                }

                for _ in 0..<measuredPairs {
                    let short = await sleep(milliseconds: shortDelay)
                    trace.readings.append(short)
                    let long = await sleep(milliseconds: longDelay)
                    trace.readings.append(long)
                }

                trace.done.signal()
            }

            trace.done.wait()
        }

        private static func sleep(milliseconds: Int64) async -> Reading {
            let duration = Duration.milliseconds(milliseconds)
            let interrupts = InterruptPath.servedLineInterrupts
            let ticks = InterruptPath.tickCount
            let start = Machine.readCounter()

            do {
                try await Task.sleep(for: duration)
            } catch {
                panic("wake measurement cancelled")
            }

            let resumed = Machine.readCounter()
            return Reading(
                milliseconds: milliseconds, start: start, resumed: resumed, ticks: InterruptPath.tickCount - ticks,
                interrupts: InterruptPath.servedLineInterrupts - interrupts)
        }

        private static func write(_ trace: Trace, mode: StaticString, cores: Int, to console: inout Console) {
            console.write("wake ")
            console.write(mode)
            field(cores, to: &console)
            field(Machine.counterFrequency, to: &console)
            field(BootTicks.ticksPerSecond, to: &console)
            field(warmupPairs, to: &console)
            console.write("\n")

            for (index, reading) in trace.readings.enumerated() {
                console.write("sample")
                field(index, to: &console)
                field(reading.milliseconds, to: &console)
                field(reading.start, to: &console)
                field(reading.resumed, to: &console)
                field(reading.ticks, to: &console)
                field(reading.interrupts, to: &console)
                console.write("\n")
            }

            console.write("wake complete\n")
        }

        private static func field<Value: BinaryInteger>(_ value: Value, to console: inout Console) {
            console.write(" ")
            console.write(decimal: value)
        }
    }
#endif
