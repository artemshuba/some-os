#if SELFTEST_DOMAIN_STOPS
    import Client
    import Counter
    import Support
    import someOS

    /// The counter under its supervisor, with the client: a life ended by a fault, and what it leaves for
    /// the next, lent the same receiver.
    ///
    /// - Context: Thread, after `Scheduler.start()`.
    enum RestartStops {
        /// How many numbers the client asks the counter about.
        private static let askedCount = 5

        /// What the client writes when it got every answer.
        private static let everyAnswer = "got 5 answers"

        /// A code the client never asks, so that the counter fails only where the sweep has it fail.
        private static let neverAsked = -1

        /// How many requests the counter's channel holds.
        private static let requestCapacity = 1

        /// Runs the two, the counter's first life ended by `stop`: the next must serve the client to the
        /// end.
        static func runRestarting(_ stop: PlannedStop) -> StopRound {
            run(stop, askingToStop: false)
        }

        /// Runs the two, the counter's supervisor asked to stop it just before `stop` ends its first life, by
        /// a fault or not: no other life may start.
        static func runAskingToStop(_ stop: PlannedStop) -> StopRound {
            run(stop, askingToStop: true)
        }

        private static func run(_ stop: PlannedStop, askingToStop isAskedToStop: Bool) -> StopRound {
            let counter = Supervisor(TypedDomain(name: Counter.name))
            let client = TypedDomain(name: Client.name)
            let channel = ConsoleChannel(name: Client.name)
            let requests = DomainServices.makeChannel(
                of: Pair<Int, Sender<Int>>.self, capacity: requestCapacity, senderHeldBy: client.holder,
                receiverHeldBy: counter.domain.holder)
            counter.domain.plannedStop = stop
            stop.supervisor = isAskedToStop ? counter : nil

            counter.start(Counter.self, granting: CounterGrant(requests: requests.second, failingCode: neverAsked))
            client.start(
                Client.self,
                granting: ClientGrant(
                    console: DomainServices.mintConsole(writingTo: channel, heldBy: client.holder),
                    requests: requests.first, count: askedCount))

            var output = SearchedOutput(lookingFor: everyAnswer)
            channel.drain(into: &output, lineStart: "")
            counter.join()
            stop.supervisor = nil
            counter.domain.plannedStop = nil

            var round = StopRound()
            round.join(client)
            round.join(counter.domain)
            check(counter, endedBy: stop, askedToStop: isAskedToStop, gaveEveryAnswer: output.isFound, in: &round)
            return round
        }

        /// Looks at the lives of `counter`, and at whether the client got every answer.
        private static func check(
            _ counter: Supervisor,
            endedBy stop: PlannedStop,
            askedToStop isAskedToStop: Bool,
            gaveEveryAnswer: Bool,
            in round: inout StopRound
        ) {
            // Its last life's is counted as the domain is joined.
            for ending in counter.recentEndings.dropLast() {
                round.count(ending)
            }

            // The last life may be a restart. Check the planned ending against the first life.
            if stop.hasEndedIt {
                let first = counter.recentEndings.first

                switch stop.ending {
                case .faultAfterEntry:
                    round.expect(first?.isFaultInCode == true, orElse: "the counter did not take the planned fault")

                case .stopAfterEntry, .stopWaiting:
                    round.expect(first?.isStop == true, orElse: "the counter did not stop as requested")
                }
            }

            if stop.hasEndedIt && isAskedToStop {
                round.expect(counter.endedLifeCount == 1, orElse: "a life started after a stop")
                return
            }

            round.expect(counter.endedLifeCount == (stop.hasEndedIt ? 2 : 1), orElse: "it did not live once more")
            round.expect(counter.recentEndings.last?.isFinish == true, orElse: "its last life did not finish")
            round.expect(gaveEveryAnswer, orElse: "its next life did not serve what was lent to it")
        }
    }
#endif
