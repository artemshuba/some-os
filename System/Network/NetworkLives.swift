#if EFI_KERNEL
    import NetworkDevice
    import NetworkService
    import Support
    import TCP
    import someOS

    /// The lives of the network service, one for each life of the network driver: each is a new service,
    /// with a secret of its own for its connections and a new listener for each server.
    ///
    /// Apart from the driver's supervisor, which keeps it, so that the two do not keep each other.
    ///
    /// - Context: Boot thread and the driver's supervising thread, under the kernel lock.
    final class NetworkLives {
        /// The life of the service under way; nil before the first.
        private(set) var current: IPv4Life?

        /// Waits on the clock shared by the network service and all its servers.
        var waitCount: Int { clock.waitCount }

        private let clock: DomainClock
        private let master: HashKey
        private let limits: TableLimits
        private let servers: [StreamServerLives]
        private var count: UInt64 = 0

        /// Lives on `clock`, whose secrets come from `master`, whose connections `limits` bounds, and
        /// whose listeners go to `servers`.
        init(clock: DomainClock, master: HashKey, limits: TableLimits, servers: [StreamServerLives]) {
            self.clock = clock
            self.master = master
            self.limits = limits
            self.servers = servers
        }

        /// Starts the next life of the service, for the life of the driver that runs as `driver` over
        /// `port`, and returns the driver's grant.
        func start(_ driver: TypedDomain, port: VirtioPort) -> NetworkGrant {
            count += 1
            #if SITE_TEST
                port.faultOnTransmit = false
            #endif

            guard let transport = TransportSettings(secret: secret(of: count), limits: limits) else {
                panic("net: the limits of the connections do not fit the link")
            }

            let life = IPv4Life(clock: clock, transport: transport, sources: servers.map { $0.link })
            current = life

            for server in servers {
                server.currentLife = life
            }

            return life.start(driver, port: port)
        }

        /// The secret of life `number`: SipHash of the number under the machine's key, so that no two lives
        /// share one and none tells another's.
        private func secret(of number: UInt64) -> HashKey {
            var bytes: [UInt8] = []
            for half: UInt64 in 0..<2 {
                let word = master.hash(number, half)
                for shift in stride(from: 0, to: UInt64.bitWidth, by: UInt8.bitWidth) {
                    bytes.append(UInt8(truncatingIfNeeded: word >> UInt64(shift)))
                }
            }

            guard let key = HashKey(bytes.span) else { panic("net: a derived secret has the wrong size") }
            return key
        }
    }
#endif
