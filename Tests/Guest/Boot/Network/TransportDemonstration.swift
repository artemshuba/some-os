#if SELFTEST_TCP
    import Drivers
    import NetworkDevice
    import NetworkService
    import Support
    import TCP
    import someOS

    /// TCP connections to the servers of ``StreamServers``, through the network service, over two lives of
    /// the driver: the first faults while connections are open, and the second is stopped. The peer on the
    /// host checks every segment. The servers live through both, with a new listener for each.
    ///
    /// The peer ends each life with a UDP datagram, since the serial line goes one way only.
    ///
    /// - Context: Boot thread under the kernel lock. Sleeping yields to the domains.
    enum TransportDemonstration {
        /// How many lives the driver and the service have.
        private static let lifeCount = 2

        /// How long the peer has for one life.
        private static let lifeSeconds: UInt64 = 60

        /// How rarely the counts are asked for: each question wakes the service, which should wake for its
        /// own deadlines.
        private static let questionTicks = BootTicks.ticksPerSecond / 2

        /// How long the peer may leave what it was sent unanswered, short enough for it to see the end.
        private static let answerTimeoutNanoseconds: UInt64 = 3_000_000_000

        /// Runs both lives, and writes whether everything came back.
        static func run(
            over device: consuming VirtioDomainDevice?, entropy: consuming VirtioDomainDevice,
            writingTo console: inout Drivers.Console
        ) {
            guard let device, let port = try? VirtioPort(opening: device) else {
                console.writeDiagnostic("tcp: no interface\n")
                return
            }

            let seeds = ServiceSeeds(port: VirtioPort(entropy))
            let before = KernelHoldings.now

            guard let first = seeds.next(), let second = seeds.next(),
                serve(over: port, secrets: [first, second], console: &console)
            else {
                console.writeDiagnostic("tcp: failed\n")
                return
            }

            // The transport can model other links, but this service must fit every segment in IPv4.
            guard let oversized = ConnectionLimits(segmentByteCount: 1461),
                let limits = TableLimits(connection: oversized)
            else {
                console.writeDiagnostic("tcp: could not construct the oversized test configuration\n")
                return
            }

            guard TransportSettings(secret: first, limits: limits) == nil else {
                console.writeDiagnostic("tcp: accepted a segment larger than the link permits\n")
                return
            }

            let after = KernelHoldings.now
            guard before.bufferPagesInUse == after.bufferPagesInUse, before.openSlotCount == after.openSlotCount,
                before.threadStacksInUse == after.threadStacksInUse, DomainRegistry.everyLineIsAtRest,
                DomainRegistry.clocksWaitedOn.isEmpty
            else {
                console.writeDiagnostic("tcp: leaked resources\n")
                return
            }

            console.writeDiagnostic("tcp: faulted, restarted, stopped, all pages, slots, stacks and waits returned\n")
        }

        /// Runs the servers, and the service with each of `secrets` under one supervisor of the driver.
        /// Returns whether every life went as it should, and the servers ended with every page back.
        private static func serve(
            over port: VirtioPort, secrets: [HashKey], console: inout Drivers.Console
        ) -> Bool {
            let clock = DomainClock.overSystemCounter()
            guard
                let connection = ConnectionLimits(answerTimeoutNanoseconds: answerTimeoutNanoseconds),
                let limits = TableLimits(connection: connection)
            else {
                return false
            }

            var transports: [TransportSettings] = []
            for secret in secrets {
                guard let transport = TransportSettings(secret: secret, limits: limits) else { return false }
                transports.append(transport)
            }

            let servers = StreamServers(clock: clock, connectionCount: limits.connectionCount)
            var lives = transports.map { IPv4Life(clock: clock, transport: $0, sources: servers.sources) }

            let lived = runLives(lives, with: servers, over: port, console: &console)

            lives.removeAll()
            return servers.end(writingTo: &console) && clock.waitCount == 0 && lived
        }

        /// Runs the service of each of `lives`, under one supervisor of the driver.
        private static func runLives(
            _ lives: [IPv4Life], with servers: StreamServers, over port: VirtioPort, console: inout Drivers.Console
        ) -> Bool {
            let supervisor = Supervisor(TypedDomain(name: NetworkDevice.name))
            var started = 0

            supervisor.mayRestart = { started < lifeCount }
            supervisor.start(NetworkDevice.self) { driver in
                port.faultOnTransmit = false
                started += 1
                servers.currentLife = lives[started - 1]
                return lives[started - 1].start(driver, port: port)
            }

            for (index, life) in lives.enumerated() {
                let number = index + 1

                guard peerIsDone(with: life, number: number, servers: servers, console: &console) else {
                    supervisor.stop()
                    supervisor.join()
                    mark("tcp: stalled in life ", number, console: &console)
                    return false
                }

                if number < lifeCount {
                    // The peer's next segment makes the driver send an answer, and fault.
                    port.faultOnTransmit = true
                    mark("tcp: fault armed ", number, console: &console)
                } else {
                    supervisor.stop()
                    supervisor.join()
                }

                guard life.endsWithItsDriver() else {
                    supervisor.stop()
                    supervisor.join()
                    mark("tcp: service outlived link in life ", number, console: &console)
                    return false
                }
            }

            let endings = supervisor.recentEndings
            return started == lifeCount && endings.count == lifeCount && endings[0].isFaultInCode
                && endings[1].isStop && port.isQuiet
        }

        /// Says that the life is ready, and waits for the peer's datagram.
        private static func peerIsDone(
            with life: IPv4Life, number: Int, servers: StreamServers, console: inout Drivers.Console
        ) -> Bool {
            guard life.counts() != nil else { return false }
            mark("tcp: ready ", number, console: &console)

            // The first peer fills the table and lets one connection time out. No question should
            // wake the service to reclaim its place before the next SYN arrives.
            let quietSeconds: UInt64 = number == 1 ? 10 : 0
            if quietSeconds > 0 {
                Scheduler.sleep(ticks: quietSeconds * BootTicks.ticksPerSecond)
            }

            for _ in 0..<((lifeSeconds - quietSeconds) * BootTicks.ticksPerSecond / questionTicks) {
                Scheduler.sleep(ticks: questionTicks)
                servers.writeNotes(to: &console)
                guard let counts = life.counts() else { return false }

                if counts.echoedDatagrams > 0 {
                    console.writeDiagnostic("tcp: received ")
                    console.write(decimal: counts.received)
                    console.write(" dropped ")
                    console.write(decimal: counts.dropped)
                    console.write(" missed ")
                    console.write(decimal: counts.missed)
                    console.write(" sent ")
                    console.write(decimal: counts.transmitted)
                    console.write("\n")
                    return true
                }
            }

            return false
        }

        private static func mark(_ message: StaticString, _ value: Int, console: inout Drivers.Console) {
            console.writeDiagnostic(message)
            console.write(decimal: value)
            console.write("\n")
        }
    }
#endif
