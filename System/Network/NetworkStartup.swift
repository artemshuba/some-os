#if EFI_KERNEL
    import Drivers
    import NetworkDevice
    import SitePublisher
    import StaticSite
    import Support
    import TCP
    import someOS
    #if SITE_TEST
        import Synchronization
    #endif

    /// The network of the interactive system: the driver of the network card, a network service for each
    /// of its lives, the web server on ``SiteLives/port`` and, with a store, the publisher of the site on
    /// ``PublisherLives/port``, each supervised, so that a fault in one starts it again without the others.
    ///
    /// The system starts it when the machine has a network card, and stops it before it powers off.
    ///
    /// - Context: Boot thread.
    final class NetworkStartup {
        /// The result of stopping the network, without references to its ports or channels.
        struct Shutdown {
            let siteLives: Int

            /// Nil when there was no publisher.
            let publisherLives: Int?

            let driverLives: Int
            let serviceEnded: Bool
            let siteEnded: Bool
            let publisherEnded: Bool
            let waitCount: Int

            /// Compares the machine with its state before the interactive services started.
            func report(from before: KernelHoldings, writingTo console: inout Drivers.Console) {
                let after = KernelHoldings.now
                console.writeDiagnostic("network stopped after ")
                console.write(decimal: siteLives)
                console.write(" lives of the web server")

                if let publisherLives {
                    console.write(", ")
                    console.write(decimal: publisherLives)
                    console.write(" of the publisher")
                }

                console.write(" and ")
                console.write(decimal: driverLives)
                console.write(" of the driver, ")

                if !serviceEnded { console.write("service did not finish cleanly, ") }
                if !siteEnded { console.write("web server did not finish cleanly, ") }
                if !publisherEnded { console.write("publisher did not finish cleanly, ") }
                if waitCount != 0 {
                    console.write("pending waits: ")
                    console.write(decimal: waitCount)
                    console.write(", ")
                }

                if serviceEnded, siteEnded, publisherEnded, waitCount == 0,
                    after.bufferPagesInUse == before.bufferPagesInUse,
                    after.openSlotCount == before.openSlotCount, after.threadStacksInUse == before.threadStacksInUse
                {
                    console.write("all pages returned\n")
                } else {
                    console.write("resources held\n")
                }
            }
        }

        private let driver = Supervisor(TypedDomain(name: NetworkDevice.name))
        private let server: SupervisedServer

        /// The publisher of the site; nil when there is no store.
        private let publisher: SupervisedServer?

        private let lives: NetworkLives

        #if SITE_TEST
            private let site: SiteLives

            /// The thread that breaks the driver when the test build's request asks.
            private var breaker: KernelThread?
        #endif

        /// Whether no life of either server is left, and none comes.
        private var haveServersEnded: Bool { server.hasEnded && publisher?.hasEnded != false }

        /// Starts the web server, and the publisher with it when there is `storage`, then the driver, whose first
        /// life starts the first service.
        private init(port: VirtioPort, master: HashKey, limits: TableLimits, storage: SiteStorage?) {
            let clock = DomainClock.overSystemCounter()
            let site = SiteLives(clock: clock, storage: storage?.reading)
            let publisher = storage.map { PublisherLives(clock: clock, storage: $0.publishing) }
            var servers: [StreamServerLives] = [site]

            if let publisher {
                servers.append(publisher)
            }

            let lives = NetworkLives(clock: clock, master: master, limits: limits, servers: servers)
            self.lives = lives
            server = SupervisedServer(
                StaticSite.self, over: site, slotLimit: StaticSite.slotLimit
            ) { domain in site.grant(for: domain) }
            self.publisher = publisher.map { publisher in
                SupervisedServer(SitePublisher.self, over: publisher) { domain in publisher.grant(for: domain) }
            }

            #if SITE_TEST
                self.site = site
            #endif

            driver.start(NetworkDevice.self) { domain in lives.start(domain, port: port) }

            #if SITE_TEST
                breaker = try? Scheduler.spawnIfStackFree("site test") {
                    Self.breakOnRequest(port: port, from: site)
                }
            #endif
        }

        /// Starts the network over `network`, with secrets from `entropy`, and the site from the store that `storage`
        /// gives the rights to, or the built-in one when that is nil. Returns nil, silently, for a
        /// machine without a network card, and with a line saying so for one whose network cannot start.
        static func start(
            network: consuming VirtioDomainDevice?, entropy: consuming VirtioDomainDevice?, storage: SiteStorage?,
            writingTo console: inout Drivers.Console
        ) -> NetworkStartup? {
            guard let network else {
                return nil
            }

            // The publisher's connections have places of their own: the site's clients cannot keep it out.
            let connectionCount = StaticSite.connectionLimit + (storage == nil ? 0 : SitePublisher.connectionLimit)

            guard let entropy, let master = ServiceSeeds(port: VirtioPort(entropy)).next(),
                let port = try? VirtioPort(opening: network), let connection = ConnectionLimits(),
                let limits = TableLimits(connection: connection, connectionCount: connectionCount)
            else {
                console.writeDiagnostic("network unavailable\n")
                return nil
            }

            let startup = NetworkStartup(port: port, master: master, limits: limits, storage: storage)
            console.writeDiagnostic("network online, site on port ")
            console.write(decimal: SiteLives.port)

            if storage != nil {
                console.write(", publisher on port ")
                console.write(decimal: PublisherLives.port)
            }

            console.write("\n")
            return startup
        }

        /// Stops the driver, and with it the service, and lets the servers end. One that waits for a disk that
        /// does not answer until the tick `limit` ends once `closeStorage` has closed its store.
        func stop(untilTick limit: UInt64, closingStorageWith closeStorage: () -> Void) -> Shutdown {
            server.disconnect()
            publisher?.disconnect()
            driver.stop()
            driver.join()
            let serviceEnded = lives.current?.endsWithItsDriver() ?? true

            while !haveServersEnded, InterruptPath.tickCount < limit {
                Scheduler.sleep(ticks: 1)
            }

            if !haveServersEnded {
                closeStorage()
            }

            server.join()
            publisher?.join()

            #if SITE_TEST
                site.breakingEnds.store(true, ordering: .releasing)
                breaker?.join()
            #endif

            return Shutdown(
                siteLives: server.endedLifeCount, publisherLives: publisher?.endedLifeCount,
                driverLives: driver.endedLifeCount, serviceEnded: serviceEnded,
                siteEnded: server.gaveBack, publisherEnded: publisher?.gaveBack != false,
                waitCount: lives.waitCount)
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
