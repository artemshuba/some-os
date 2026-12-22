#if SELFTEST_TCP
    import Drivers
    import StreamEcho
    import StreamProbe
    import Support
    import Transport
    import someOS

    /// The servers behind the ports of the TCP scenario: the echo (RFC 862) and the stream probe, each in
    /// a domain of its own that outlives the lives of the network service, a port whose server never
    /// accepts, and one whose server breaks the rules.
    ///
    /// The probe is supervised: a life that faults is followed by one that listens on the same port, in
    /// the same life of the service.
    ///
    /// - Context: Boot thread and the probe's supervising thread, under the kernel lock.
    final class StreamServers {
        /// The port of the echo server.
        static let echoPort: UInt16 = 7

        /// The port of the stream probe.
        static let probePort: UInt16 = 2007

        /// The port of the server that never accepts.
        static let silentPort: UInt16 = 2008

        /// The port of the server that breaks the rules.
        static let roguePort: UInt16 = 2009

        /// How many connections the probe may have at once.
        private static let probeConnectionLimit = 4

        /// How many connections may wait at the port of the server that never accepts.
        private static let silentConnectionLimit = 2

        /// How many listeners can wait for the echo: the next life's comes while it may still end the
        /// streams of the last.
        private static let listenerCapacity = 2

        /// How many pages the probe's streams may hold: two for each stream, and the pages of a write that
        /// waits for the one before.
        private static let probePageLimit = 16

        /// How many notes of the probe can wait for the boot thread.
        private static let noteCapacity = 32

        /// The ports of the scenario, for each life of the network service.
        let sources: [ListenerSource]

        /// The life of the network service under way, which a probe that started again listens to.
        var currentLife: IPv4Life? {
            get { probeLives.currentLife }
            set { probeLives.currentLife = newValue }
        }

        private let echo = TypedDomain(name: StreamEcho.name)
        private let echoPages: PageAccount
        private let echoLink: StreamServerLink

        private let probe = Supervisor(TypedDomain(name: StreamProbe.name))
        private let probeLives: ProbeLives
        private let notes: Receiver<ProbeNote>

        private let silent = SilentPort(port: silentPort, connectionLimit: silentConnectionLimit)
        private let rogue = RoguePort(port: roguePort, connectionLimit: 1)

        /// Starts the servers, whose deadlines are on `clock`. The echo port takes as many connections as
        /// the service has places.
        init(clock: DomainClock, connectionCount: Int) {
            // A page for each stream, and as many for those of the life before, which may still be ending.
            echoPages = PageAccount(pageLimit: 2 * connectionCount)
            let listeners = DomainServices.makeChannel(
                of: StreamListener.self, capacity: Self.listenerCapacity, senderHeldBy: .kernel,
                receiverHeldBy: echo.holder)
            echo.start(
                StreamEcho.self,
                granting: StreamEchoGrant(
                    listeners: listeners.second,
                    allowance: DomainServices.mintAllowance(over: echoPages, heldBy: echo.holder)))
            echoLink = StreamServerLink(
                port: Self.echoPort, connectionLimit: connectionCount, listeners: listeners.first)

            let notes = DomainServices.makeChannel(
                of: ProbeNote.self, capacity: Self.noteCapacity, senderHeldBy: .kernel, receiverHeldBy: .kernel)
            self.notes = notes.second
            let probeLink = StreamServerLink(port: Self.probePort, connectionLimit: Self.probeConnectionLimit)
            probeLives = ProbeLives(
                link: probeLink, pages: PageAccount(pageLimit: Self.probePageLimit), clock: clock,
                notes: notes.first)
            sources = [echoLink, probeLink, silent, rogue]

            // The supervisor keeps what it starts each life with, and nothing that keeps it.
            let lives = probeLives
            probe.mayRestart = { lives.mayRestart }
            probe.start(StreamProbe.self) { domain in lives.grant(for: domain) }
        }

        /// Writes what the probe saw since the last time.
        func writeNotes(to console: inout Drivers.Console) {
            while let note = notes.receiveWithoutWaiting() {
                console.writeDiagnostic("tcp: probe: ")
                console.write(Self.text(of: note))
                console.write("\n")
            }
        }

        /// Lets every server go, and waits for those in domains to end. Returns whether they ended by
        /// themselves, with every page back.
        func end(writingTo console: inout Drivers.Console) -> Bool {
            currentLife = nil
            echoLink.disconnect()
            probeLives.link.disconnect()
            silent.close()
            rogue.close()

            let echoFinished = echo.join().isFinish
            probe.join()
            writeNotes(to: &console)

            let probeFinished = probe.recentEndings.last?.isFinish == true && !probe.gaveUp
            return echoFinished && probeFinished && echoPages.pagesInUse == 0
                && probeLives.pages.pagesInUse == 0
        }

        /// What the console says for `note`.
        private static func text(of note: ProbeNote) -> StaticString {
            switch note {
            case .finishResumed: "finish resumed"
            case .readTimedOut: "read timed out"
            case .writeTimedOut: "write timed out"
            case .bytesKept: "write timed out, bytes kept"
            case .acceptEnded: "accept ended"
            case .readEnded: "read ended"
            case .writeEnded: "write ended"
            case .unexpected: "unexpected"
            }
        }
    }
#endif
