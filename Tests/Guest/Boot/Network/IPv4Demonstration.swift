#if SELFTEST_NET
    import Drivers
    import NetworkDevice
    import NetworkService
    import Support
    import someOS

    /// Only time and counters cross the boot thread. The peer checks all packet bytes.
    /// - Context: Boot thread under the kernel lock. Sleeping yields to both domains.
    enum IPv4Demonstration {
        /// The time on the service's clock, which the boot thread sets.
        private final class SetTime {
            var nanoseconds: UInt64 = 0
        }

        private static let second: UInt64 = 1_000_000_000

        /// How long the service is left alone at a deadline, so that only the deadline can wake it.
        private static let quietTicks = BootTicks.ticksPerSecond / 2

        /// How often the counts are asked for before an exchange counts as stalled.
        private static let questionLimit = 10 * BootTicks.ticksPerSecond

        /// Exercises the same port twice with independent driver and service grants.
        static func run(_ port: VirtioPort, console: inout Drivers.Console) -> Bool {
            for number in 1...2 {
                let time = SetTime()
                let clock = DomainClock { time.nanoseconds }
                let life = IPv4Life(clock: clock)
                let supervisor = Supervisor(TypedDomain(name: NetworkDevice.name))
                supervisor.start(NetworkDevice.self) { life.start($0, port: port) }
                let complete = exchange(life, time, number: number, console: &console)
                supervisor.stop()
                supervisor.join()

                guard life.endsWithItsDriver(), clock.waitCount == 0 else {
                    console.writeDiagnostic("ip: service outlived link\n")
                    return false
                }

                guard supervisor.recentEndings.first?.isStop == true, port.isQuiet else {
                    console.writeDiagnostic("ip: teardown failed\n")
                    return false
                }

                guard complete else { return false }
            }

            console.writeDiagnostic("ip: two clean lives\n")
            return true
        }

        /// Freeze time between milestones. The peer waits for the expiry mark before sending the next
        /// UDP datagram and ignores the first resolution request.
        private static func exchange(
            _ life: IPv4Life, _ time: SetTime, number: Int, console: inout Drivers.Console
        ) -> Bool {
            var isReady = false
            var sent = 0

            for _ in 0..<questionLimit {
                guard let counts = life.counts() else { break }
                sent = counts.transmitted

                if !isReady {
                    isReady = true
                    mark("ip: ready ", number, console: &console)
                } else if time.nanoseconds == 0 && sent == 5 && counts.dropped == 1 {
                    time.nanoseconds = 60 * second
                    mark("ip: expired ", number, console: &console)
                } else if time.nanoseconds == 60 * second && sent == 6 {
                    time.nanoseconds = 61 * second
                    Scheduler.sleep(ticks: quietTicks)

                    // The answer tells what was sent before the question woke the service.
                    guard let retried = life.counts(), retried.transmitted > sent else { break }
                } else if sent == 9 {
                    return counts.received == 9 && counts.dropped == 1 && time.nanoseconds == 61 * second
                }
            }

            mark("ip: stalled after TX ", sent, console: &console)
            return false
        }

        private static func mark(_ message: StaticString, _ value: Int, console: inout Drivers.Console) {
            console.writeDiagnostic(message)
            console.write(decimal: value)
            console.write("\n")
        }
    }
#endif
