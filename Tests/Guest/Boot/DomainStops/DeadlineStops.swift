#if SELFTEST_DOMAIN_STOPS
    import Sleeper
    import Support

    /// Sleeper, stopped: tasks asleep on a clock, waits for a message with a deadline, and the deadlines
    /// they leave when a message or a cancellation ends them.
    ///
    /// - Context: Thread, after `Scheduler.start()`.
    enum DeadlineStops {
        /// Runs sleeper's life that finishes, ended by `stop`.
        static func run(_ stop: PlannedStop) -> StopRound {
            let lives = SleeperLives()
            lives.domain.plannedStop = stop
            lives.domain.start(Sleeper.self, granting: lives.grant(faults: [false]))

            var output = DiscardedOutput()
            lives.channel.drain(into: &output, lineStart: "")

            var round = StopRound()
            round.join(lives.domain)
            round.expect(lives.clock.waitCount == 0, orElse: "its clock kept a wait")
            round.expect(DomainRegistry.clocksWaitedOn.isEmpty, orElse: "the scheduler still looks at its clock")
            return round
        }
    }
#endif
