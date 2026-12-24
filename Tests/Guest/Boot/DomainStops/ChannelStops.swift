#if SELFTEST_DOMAIN_STOPS
    import Ping
    import Pong
    import Support
    import someOS

    /// Ping and pong, one of them stopped: capabilities inside messages, cancelled waits, channels inside
    /// channels.
    ///
    /// - Context: Thread, after `Scheduler.start()`.
    enum ChannelStops {
        /// How many round trips ping makes: more than it keeps ahead of their answers, so that both sides
        /// wait, and few, as a sweep runs the round once for every entry in it.
        private static let roundTrips = 12

        /// Runs the two, ping ended by `stop`.
        static func runStoppingPing(_ stop: PlannedStop) -> StopRound {
            let ping = TypedDomain(name: Ping.name)
            ping.plannedStop = stop
            return run(ping, TypedDomain(name: Pong.name))
        }

        /// Runs the two, pong ended by `stop`.
        static func runStoppingPong(_ stop: PlannedStop) -> StopRound {
            let pong = TypedDomain(name: Pong.name)
            pong.plannedStop = stop
            return run(TypedDomain(name: Ping.name), pong)
        }

        /// Runs `ping` and `pong` as ``ChannelDemonstration`` does, and stops ping once pong was stopped.
        private static func run(_ ping: TypedDomain, _ pong: TypedDomain) -> StopRound {
            let pingChannel = ConsoleChannel(name: Ping.name)
            let pongChannel = ConsoleChannel(name: Pong.name, sharingReadinessWith: pingChannel)
            let requests = DomainServices.makeChannel(
                of: Pair<Int, Sender<Int>>.self, capacity: Ping.requestCapacity, senderHeldBy: ping.holder,
                receiverHeldBy: pong.holder)
            let handoff = DomainServices.makeChannel(
                of: someOS.Console.self, capacity: 1, senderHeldBy: ping.holder, receiverHeldBy: pong.holder)

            ping.start(
                Ping.self,
                granting: PingGrant(
                    console: DomainServices.mintConsole(writingTo: pingChannel, heldBy: ping.holder),
                    consoles: ChannelDemonstration.consoles(heldBy: ping.holder, carrying: pongChannel),
                    requests: requests.first, handoff: handoff.first, roundTrips: roundTrips,
                    slotLimit: ping.slotLimit))
            pong.start(Pong.self, granting: PongGrant(requests: requests.second, consoles: handoff.second))

            // Ping keeps a sender of its own answers' channel, so it would wait for ever for the answer a
            // stopped pong owes it.
            let follower = Scheduler.spawn("follower") {
                if pong.join().isStop {
                    ping.stop()
                }
            }

            var output = DiscardedOutput()
            ConsoleChannel.drain([pingChannel, pongChannel], into: &output, lineStart: "")

            follower.join()

            var round = StopRound()
            round.join(ping)
            round.join(pong)
            return round
        }
    }
#endif
