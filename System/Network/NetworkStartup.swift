#if EFI_KERNEL
    import Drivers
    import NetworkDevice
    import StaticSite
    import Support
    import TCP
    import someOS
    #if SITE_TEST
        import Synchronization
    #endif

    /// The network of the interactive system: the driver of the network card, a network service for each
    /// of its lives, and the web server on ``SiteLives/port``, each supervised, so that a fault in one
    /// starts it again without the others.
    ///
    /// The system starts it when the machine has a network card, and stops it before it powers off.
    ///
    /// - Context: Boot thread.
    final class NetworkStartup {
        /// The result of stopping the network, without references to its ports or channels.
        struct Shutdown {
            let serverLives: Int
            let driverLives: Int
            let balanced: Bool

            /// Compares the machine with its state before the interactive services started.
            func report(from before: KernelHoldings, writingTo console: inout Drivers.Console) {
                let after = KernelHoldings.now
                console.writeDiagnostic("network stopped after ")
                console.write(decimal: serverLives)
                console.write(" lives of the web server and ")
                console.write(decimal: driverLives)
                console.write(" of the driver, ")

                if balanced, after.bufferPagesInUse == before.bufferPagesInUse,
                    after.openSlotCount == before.openSlotCount, after.threadStacksInUse == before.threadStacksInUse
                {
                    console.write("all pages returned\n")
                } else {
                    console.write("resources held\n")
                }
            }
        }

        /// How long the web server may take to end once the network has, before what it waits for is closed.
        private static let serverEndTicks = 3 * BootTicks.ticksPerSecond

        private let driver = Supervisor(TypedDomain(name: NetworkDevice.name))
        private let server: Supervisor
        private let site: SiteLives
        private let lives: NetworkLives

        #if SITE_TEST
            /// The thread that breaks the driver when the test build's request asks.
            private var breaker: KernelThread?
        #endif

        /// Starts the web server, which reads the published site through `storage`, then the driver, whose first
        /// life starts the first service.
        private init(port: VirtioPort, master: HashKey, limits: TableLimits, storage: SupervisedStoreRight?) {
            let clock = DomainClock.overSystemCounter()
            let site = SiteLives(clock: clock, connectionLimit: limits.connectionCount, storage: storage)
            let lives = NetworkLives(clock: clock, master: master, limits: limits, site: site)
            let server = Supervisor(
                TypedDomain(
                    name: StaticSite.name, slotLimit: StaticSite.slotLimit(forConnections: limits.connectionCount)))
            self.server = server
            self.site = site
            self.lives = lives

            // Each supervisor keeps what it starts each life with, and nothing that keeps it.
            server.whenLetGo = { site.hasEnded = true }
            server.start(StaticSite.self) { domain in site.grant(for: domain) }
            driver.start(NetworkDevice.self) { domain in lives.start(domain, port: port) }

            #if SITE_TEST
                breaker = try? Scheduler.spawnIfStackFree("site test") {
                    Self.breakOnRequest(port: port, from: site)
                }
            #endif
        }

        /// Starts the network over `network`, with secrets from `entropy`, and the site from the store that `storage`
        /// is a right to, or the built-in one when that is nil. Returns nil, silently, for a
        /// machine without a network card, and with a line saying so for one whose network cannot start.
        static func start(
            network: consuming VirtioDomainDevice?, entropy: consuming VirtioDomainDevice?,
            storage: SupervisedStoreRight?,
            writingTo console: inout Drivers.Console
        ) -> NetworkStartup? {
            guard let network else {
                return nil
            }

            guard let entropy, let master = ServiceSeeds(port: VirtioPort(entropy)).next(),
                let port = try? VirtioPort(opening: network), let connection = ConnectionLimits(),
                let limits = TableLimits(connection: connection)
            else {
                console.writeDiagnostic("network unavailable\n")
                return nil
            }

            let startup = NetworkStartup(port: port, master: master, limits: limits, storage: storage)
            console.writeDiagnostic("network online, site on port ")
            console.write(decimal: SiteLives.port)
            console.write("\n")
            return startup
        }

        /// Stops the driver, and with it the service, and lets the web server end. One that waits for a disk that
        /// does not answer ends once `closeStorage` has closed its store.
        func stop(closingStorageWith closeStorage: () -> Void) -> Shutdown {
            site.currentLife = nil
            site.link.disconnect()
            driver.stop()
            driver.join()
            let serviceEnded = lives.current?.endsWithItsDriver() ?? true
            let limit = InterruptPath.tickCount + Self.serverEndTicks

            while !site.hasEnded, InterruptPath.tickCount < limit {
                Scheduler.sleep(ticks: 1)
            }

            if !site.hasEnded {
                closeStorage()
            }

            server.join()

            #if SITE_TEST
                site.breakingEnds.store(true, ordering: .releasing)
                breaker?.join()
            #endif

            let serverFinished = server.recentEndings.last?.isFinish == true
            return Shutdown(
                serverLives: server.endedLifeCount, driverLives: driver.endedLifeCount,
                balanced: serviceEnded && serverFinished && site.pages.pagesInUse == 0)
        }

        #if SITE_TEST
            /// Arms a fault of the driver at its next transmission for each request of the web server in
            /// `site`, and tells the server once it is armed, until the network stops.
            private static func breakOnRequest(port: VirtioPort, from site: SiteLives) {
                while !site.breakingEnds.load(ordering: .acquiring) {
                    guard let armed = site.linkFaults.receiveWithoutWaiting() else {
                        Scheduler.sleep(ticks: 1)
                        continue
                    }

                    port.faultOnTransmit = true
                    _ = armed.sendWithoutWaiting(true)
                }
            }
        #endif
    }
#endif
