import TCP
import Testing

struct ConnectionTableTests {
    private static let second: UInt64 = 1_000_000_000

    @Test func connectionsAreKeptApart() throws {
        let bench = try TableBench()
        var first = TableClient(bench, address: 1)
        var second = TableClient(bench, address: 2)
        var third = TableClient(bench, address: 1, port: 50_001)
        let ids = [try first.connect(), try second.connect(), try third.connect()]
        #expect(bench.nextChange() == nil)

        try first.send(.acknowledge, [1])
        try second.send(.acknowledge, [2])
        try third.send(.acknowledge, [3])

        for (index, id) in ids.enumerated() {
            #expect(bench.read(id) == [UInt8(index + 1)])
            #expect(bench.read(id) == nil)
        }

        #expect(bench.table.remoteEndpoint(of: ids[2]) == Endpoint(address: 1, port: 50_001))
        #expect(bench.table.localPort(of: ids[2]) == TableBench.port)
        #expect([bench.nextChange(), bench.nextChange(), bench.nextChange()] == ids)

        #expect(bench.write([9], to: ids[1]) == .accepted(1))
        #expect(bench.drain().filter { !$0.segment.payload.isEmpty }.map(\.remoteAddress) == [2])
    }

    @Test func whatBelongsToNoConnectionIsRefused() throws {
        let bench = try TableBench()
        let stranger = TableClient(bench)
        try stranger.send(.acknowledge, [1])
        try bench.receive(SampleSegment(destinationPort: 99, bits: .synchronize), from: 5)
        try stranger.send(.reset)

        let answers = bench.drain()
        #expect(answers.map(\.remoteAddress) == [1, 5])
        #expect(answers.map(\.segment.bits) == [.reset, [.reset, .acknowledge]])

        for _ in 0..<100 {
            try stranger.send(.acknowledge, [1])
        }

        #expect(bench.drain().count == 8, "the rest is not worth memory")
    }

    // MARK: - Places

    @Test func halfOpenConnectionsLeaveRoomForOthers() throws {
        let bench = try TableBench()
        var client = TableClient(bench)
        let id = try client.connect()
        var strangers = (10..<13).map { TableClient(bench, address: $0) }

        #expect(try strangers[0].synchronize())
        #expect(try strangers[1].synchronize())
        #expect(try !strangers[2].synchronize(), "a third waits for one of them")
        #expect(bench.table.refusedConnectionCount == 1)

        try client.send(.acknowledge, [1])
        #expect(bench.read(id) == [1])

        // The peer sends its SYN again, and by then a place is free.
        try strangers[0].send(.reset)
        #expect(bench.drain().isEmpty)
        #expect(try strangers[2].synchronize())
    }

    @Test func aPlaceComesBackWhenNobodyAnswers() throws {
        let bench = try TableBench(connectionCount: 1, halfOpenCount: 1)
        var silent = TableClient(bench, address: 1)
        var client = TableClient(bench, address: 2)
        #expect(try silent.synchronize())
        #expect(try !client.synchronize())

        var answerCount = 0

        while let deadline = bench.table.nextDeadline {
            bench.wait(nanoseconds: deadline.nanoseconds - bench.now.nanoseconds)
            answerCount += bench.drain().count
        }

        #expect(answerCount == 5)
        #expect(bench.accept() == nil, "it was never anybody's")
        _ = try client.connect()
    }

    @Test func anEndedConnectionKeepsItsNameUntilItIsReleased() throws {
        let bench = try TableBench(connectionCount: 1, halfOpenCount: 1)
        var client = TableClient(bench)
        let id = try client.connect()
        try client.send(.reset)
        #expect(bench.drain().isEmpty)

        #expect(bench.nextChange() == id)
        #expect(bench.table.state(of: id) == .closed)
        #expect(bench.read(id) == nil)
        #expect(try !client.synchronize(), "the place is taken")

        bench.use { $0.release(id) }
        #expect(bench.drain().isEmpty)
        let next = try client.connect()
        #expect(next != id)
    }

    // MARK: - Releasing

    @Test func aReleasedConnectionStillSendsWhatWasWritten() throws {
        let bench = try TableBench()
        var client = TableClient(bench)
        let id = try client.connect()
        _ = bench.write([1, 2, 3], to: id)
        bench.use { $0.release(id) }

        let last = client.received()
        #expect(last.map(\.payload) == [[1, 2, 3]])
        #expect(last.map(\.bits) == [[.finish, .push, .acknowledge]])
        #expect(bench.nextChange() == nil)
    }

    @Test func dataForAReleasedConnectionIsRefused() throws {
        let bench = try TableBench()
        var unread = TableClient(bench, address: 1)
        let first = try unread.connect()
        try unread.send(.acknowledge, [1])
        bench.use { $0.release(first) }
        #expect(unread.received().map(\.bits) == [[.reset, .acknowledge]])

        var late = TableClient(bench, address: 2)
        let second = try late.connect()
        bench.use { $0.release(second) }
        #expect(late.received().map(\.bits) == [[.finish, .acknowledge]])
        try late.send(acknowledging: 1, [1])
        #expect(late.received().map(\.bits) == [[.reset, .acknowledge]])
        #expect(bench.table.nextDeadline == nil, "both places are free")
    }

    @Test(arguments: [false, true])
    func releasingUnreadFinalBytesInformsThePeer(releaseFirst: Bool) throws {
        let bench = try TableBench(connectionCount: 1, halfOpenCount: 1)
        var client = TableClient(bench)
        let id = try client.connect()

        if releaseFirst {
            bench.use { $0.release(id) }
            #expect(client.received().map(\.bits) == [[.finish, .acknowledge]])
            try client.send([.finish, .acknowledge], acknowledging: 1, [7])
        } else {
            try client.send([.finish, .acknowledge], [7])
            bench.use { $0.release(id) }
        }

        #expect(client.received().map(\.bits) == [[.reset, .acknowledge]])
        #expect(bench.table.nextDeadline == nil)
        #expect(try client.synchronize(), "the sole place is available again")
    }

    // MARK: - TIME-WAIT

    /// Opens a connection, and has both sides close it, this one first.
    private static func closeFirst(_ client: inout TableClient) throws {
        let id = try client.connect()
        client.bench.use { $0.release(id) }
        #expect(client.received().map(\.bits) == [[.finish, .acknowledge]])
        try client.send([.finish, .acknowledge], acknowledging: 1)
        #expect(client.received().map(\.bits) == [.acknowledge])
    }

    @Test func aClosedConnectionWaitsWithoutItsPlace() throws {
        let bench = try TableBench(connectionCount: 1, halfOpenCount: 1)
        var first = TableClient(bench, address: 1)
        try Self.closeFirst(&first)
        bench.wait(nanoseconds: 10 * Self.second)

        // The place is free, and the first peer is still answered.
        var second = TableClient(bench, address: 2)
        _ = try second.connect()
        try first.send([.finish, .acknowledge], acknowledging: 1)
        let answer = first.received()
        #expect(answer.map(\.bits) == [.acknowledge])
        #expect(answer.map(\.acknowledgment) == [first.initial &+ 2])
        #expect(answer.map(\.sequence) == [first.hostInitial &+ 2])

        try first.send(at: 1, acknowledging: 1)
        #expect(first.received().isEmpty, "two sides would answer each other for ever")

        #expect(bench.table.nextDeadline?.nanoseconds == bench.now.nanoseconds + 60 * Self.second)
        bench.wait(nanoseconds: 60 * Self.second)
        #expect(bench.drain().isEmpty)
        try first.send([.finish, .acknowledge], acknowledging: 1)
        #expect(first.received().map(\.bits) == [.reset], "nobody remembers it")
    }

    @Test func aNewSynchronizeAtExpiryNeedsNoPriorTimerPoll() throws {
        let bench = try TableBench()
        var client = TableClient(bench)
        try Self.closeFirst(&client)
        bench.wait(nanoseconds: 60 * Self.second)

        // The receive batch runs before nextSegment at this instant.
        #expect(try client.synchronize(), "the old sequence space was forgotten")
    }

    @Test func anExpiredConnectionCanKeepItsNameWhileItsPeerReconnects() throws {
        let bench = try TableBench()
        var client = TableClient(bench)
        let old = try client.connect()
        bench.use { $0.close(old) }
        #expect(client.received().map(\.bits) == [[.finish, .acknowledge]])
        try client.send([.finish, .acknowledge], acknowledging: 1)
        #expect(client.received().map(\.bits) == [.acknowledge])
        bench.wait(nanoseconds: 60 * Self.second)

        #expect(try client.synchronize())
        #expect(bench.table.state(of: old) == .closed)
        bench.use { $0.release(old) }
    }

    @Test func aWaitingConnectionGivesWayToANewOneOfThePeer() throws {
        let bench = try TableBench()
        var client = TableClient(bench)
        try Self.closeFirst(&client)
        let last = client.hostInitial &+ 2

        var again = client
        again.initial = client.initial &+ 2
        #expect(try again.synchronize())
        #expect(Int32(bitPattern: again.hostInitial &- last) >= 65_536, "its numbers are past the old ones")
        try again.send()
        #expect(bench.accept() != nil)
    }

    @Test func aLateSynchronizeOpensNothing() throws {
        let bench = try TableBench()
        var client = TableClient(bench)
        try Self.closeFirst(&client)

        try client.send(.synchronize, at: -1)
        #expect(client.received().map(\.bits) == [.acknowledge])
    }

    @Test func theConnectionThatWaitedLongestMakesRoom() throws {
        let bench = try TableBench(timeWaitCount: 3)
        var clients = (1...5).map { TableClient(bench, address: $0) }

        for index in clients.indices {
            try Self.closeFirst(&clients[index])
            bench.wait(nanoseconds: Self.second)
        }

        #expect(bench.table.forgottenConnectionCount == 2)

        for (index, client) in clients.enumerated() {
            try client.send([.finish, .acknowledge], acknowledging: 1)
            #expect(client.received().map(\.bits) == [index < 2 ? .reset : .acknowledge])
        }
    }

    // MARK: - Many at once

    @Test func connectionsTakeTurns() throws {
        let bench = try TableBench()
        var first = TableClient(bench, address: 1)
        var second = TableClient(bench, address: 2)
        let ids = [try first.connect(), try second.connect()]

        for id in ids {
            _ = bench.write(SampleSegment.data(4380), to: id)
        }

        let turns = bench.drain().map(\.remoteAddress)
        #expect(turns.count == 6)
        #expect(zip(turns, turns.dropFirst()).allSatisfy { $0 != $1 })
    }

    @Test func randomSegmentsLeaveEveryPlaceUsable() throws {
        let bench = try TableBench(
            connection: ConnectionLimits(
                timeWaitNanoseconds: Self.second, finishWaitNanoseconds: Self.second,
                answerTimeoutNanoseconds: 2 * Self.second, synchronizeRetryCount: 1))
        var random = RandomBytes(seed: 0x7ab1e)
        var owned: [ConnectionID] = []
        var connectionCount = 0

        for _ in 0..<60_000 {
            let anyBits = SampleSegment.Bits(rawValue: UInt8(random.next(below: 64)))
            let segment = SampleSegment(
                sourcePort: 1 + random.next(below: 3), destinationPort: 8_080 + random.next(below: 20) / 19,
                sequence: UInt32(random.next(below: 4000)), acknowledgment: UInt32.random(&random, near: bench),
                bits: [.synchronize, .acknowledge, anyBits][random.next(below: 3)], window: random.next(below: 65_536),
                payload: SampleSegment.data(random.next(below: 4) * 5))
            try bench.receive(segment, from: UInt32(random.next(below: 3)))

            for sent in bench.drain() {
                bench.lastSequence = sent.segment.sequence
            }

            // Now and then the port closes for a moment, or a connection has to wait to be accepted.
            if random.next(below: 500) == 0 {
                bench.use {
                    $0.stopListening(on: TableBench.port)
                    $0.listen(on: TableBench.port, connectionLimit: 4)
                }
            }

            let accepts = random.next(below: 8) == 0

            while let id = (accepts ? bench.accept() : nil) ?? bench.nextChange() {
                if !owned.contains(id) {
                    owned.append(id)
                    connectionCount += 1
                }

                _ = bench.read(id)
                _ = bench.write([1, 2, 3], to: id)

                // Nothing more happens to one that has ended.
                if bench.table.state(of: id) == .closed || random.next(below: 4) == 0 {
                    owned.removeAll { $0 == id }
                    bench.use { $0.release(id) }
                }
            }

            bench.wait(nanoseconds: UInt64(random.next(below: 200_000_000)))
        }

        #expect(connectionCount > 100)
        bench.use { $0.stopListening(on: TableBench.port) }

        for id in owned {
            bench.use { $0.release(id) }
        }

        while let deadline = bench.table.nextDeadline {
            bench.wait(nanoseconds: deadline.nanoseconds - bench.now.nanoseconds)
            _ = bench.drain()
        }

        _ = bench.drain()
        bench.use { $0.listen(on: TableBench.port, connectionLimit: 4) }

        for address: UInt32 in 10..<14 {
            var client = TableClient(bench, address: address)
            _ = try client.connect()
        }
    }
}

extension UInt32 {
    /// A number that is often the one the table expects next.
    fileprivate static func random(_ random: inout RandomBytes, near bench: TableBench) -> UInt32 {
        bench.lastSequence &+ UInt32(random.next(below: 4))
    }
}
