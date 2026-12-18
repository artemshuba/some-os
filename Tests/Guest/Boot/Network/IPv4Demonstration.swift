#if SELFTEST_NET
    import Drivers
    import NetworkDevice
    import NetworkService
    import Support
    import someOS

    /// Only time and counters cross the boot thread. The peer checks all packet bytes.
    /// - Context: Boot thread under the kernel lock. Sleeping yields to both domains.
    enum IPv4Demonstration {
        /// Exercises the same port twice with independent driver and service grants.
        static func run(_ port: VirtioPort, console: inout Drivers.Console) -> Bool {
            for number in 1...2 {
                let life = IPv4Life()
                let supervisor = Supervisor(TypedDomain(name: NetworkDevice.name))
                supervisor.start(NetworkDevice.self) { life.start($0, port: port) }
                let complete = exchange(life, number: number, console: &console)
                supervisor.stop()
                supervisor.join()
                let stopped = complete && stoppedWithDriver(life)
                life.clock = nil
                guard life.client.join().isFinish, supervisor.recentEndings.first?.isStop == true,
                    port.isQuiet, life.balanced
                else {
                    console.writeDiagnostic("ip: teardown failed\n")
                    return false
                }

                guard complete else { return false }
                guard stopped else {
                    console.writeDiagnostic("ip: service outlived link\n")
                    return false
                }
            }

            console.writeDiagnostic("ip: two clean lives\n")
            return true
        }

        /// Keep the publisher alive until the service observes that the driver is gone.
        /// Close the clock in the caller even on failure so a broken service can still join.
        private static func stoppedWithDriver(_ life: IPv4Life) -> Bool {
            guard life.clock?.sendWithoutWaiting(62_000_000_000) == true else { return false }

            for _ in 0..<BootTicks.ticksPerSecond {
                if life.progress?.isAbandoned == true { return true }
                Scheduler.sleep(ticks: 1)
            }

            return false
        }

        /// Freeze time between milestones. The peer waits for the expiry acknowledgement
        /// before sending the next UDP datagram and ignores the first resolution request.
        private static func exchange(_ life: IPv4Life, number: Int, console: inout Drivers.Console) -> Bool {
            let second: UInt64 = 1_000_000_000
            var time: UInt64 = 0
            var ready = false
            var expired = false
            var sent = 0
            guard life.clock?.sendWithoutWaiting(time) == true else { return false }

            for _ in 0..<(10 * BootTicks.ticksPerSecond) {
                Scheduler.sleep(ticks: 1)
                guard let counts = life.progress?.receiveWithoutWaiting() else {
                    if life.progress?.isAbandoned == true { break }
                    continue
                }

                sent = counts.transmitted

                if !ready {
                    ready = true
                    mark("ip: ready ", number, console: &console)
                } else if time == 0 && sent == 5 && counts.dropped == 1 {
                    time = 60 * second
                } else if time == 60 * second && !expired {
                    expired = true
                    mark("ip: expired ", number, console: &console)
                } else if expired && sent == 6 {
                    time = 61 * second
                } else if sent == 9 {
                    return counts.received == 9 && counts.dropped == 1 && time == 61 * second
                }

                guard life.clock?.sendWithoutWaiting(time) == true else { break }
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
