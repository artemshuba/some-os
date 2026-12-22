import TCP
import Testing

/// The ports of a connection table, and the connections that wait to be accepted there.
struct ListenerTests {
    private static let otherPort = SampleSegment.hostPort + 1

    @Test func connectionsWaitInOrderUntilTheyAreAccepted() throws {
        let bench = try TableBench()
        var clients = (1...3).map { TableClient(bench, address: $0) }

        for index in clients.indices {
            try clients[index].establish()
            try clients[index].send(.acknowledge, [UInt8(index)])
        }

        #expect(bench.nextChange() == nil, "they are nobody's yet")

        for address: UInt32 in 1...3 {
            let accepted = bench.accept()
            let id = try #require(accepted)
            #expect(bench.table.remoteEndpoint(of: id).address == address)
            #expect(bench.read(id) == [UInt8(address - 1)], "what came before was kept")
        }

        #expect(bench.accept() == nil)
        #expect(bench.nextChange() == nil)
    }

    @Test func aPeerThatClosedIsStillAccepted() throws {
        let bench = try TableBench()
        var client = TableClient(bench)
        try client.establish()
        try client.send([.finish, .acknowledge], [1, 2])

        let accepted = bench.accept()
        let id = try #require(accepted)
        #expect(bench.read(id) == [1, 2])
        #expect(bench.table.state(of: id) == .closeWait)
        #expect(bench.write([3], to: id) == .accepted(1))
    }

    @Test func aConnectionThatEndsBeforeItIsAcceptedLeavesTheLine() throws {
        let bench = try TableBench()
        var clients = (1...4).map { TableClient(bench, address: $0) }

        for index in clients.indices {
            try clients[index].establish()
        }

        // One from the middle, then the first, then the last.
        for index in [1, 0, 3] {
            try clients[index].send(.reset)
        }

        #expect(bench.drain().isEmpty)
        let accepted = bench.accept()
        let id = try #require(accepted)
        #expect(bench.table.remoteEndpoint(of: id).address == 3)
        #expect(bench.accept() == nil)

        for address: UInt32 in 10..<13 {
            var client = TableClient(bench, address: address)
            _ = try client.connect()
        }
    }

    // MARK: - Limits

    @Test func aPortThatAcceptsNothingLeavesPlacesToOthers() throws {
        let bench = try TableBench()
        bench.use {
            $0.listen(on: TableBench.port, connectionLimit: 2)
            $0.listen(on: UInt16(Self.otherPort), connectionLimit: 2)
        }

        for address: UInt32 in 1...2 {
            var client = TableClient(bench, address: address)
            try client.establish()
        }

        var late = TableClient(bench, address: 3)
        #expect(try !late.synchronize(), "the port is full")
        #expect(bench.table.refusedConnectionCount == 1)

        for address: UInt32 in 1...2 {
            var client = TableClient(bench, address: address, hostPort: Self.otherPort)
            let id = try client.connect()
            #expect(bench.table.localPort(of: id) == UInt16(Self.otherPort))
        }

        #expect(bench.accept(on: Self.otherPort) == nil, "each port has a line of its own")
        #expect(bench.accept() != nil)
        #expect(try !late.synchronize(), "an accepted connection still has its place")
    }

    @Test func aReleasedConnectionCountsUntilItIsOver() throws {
        let bench = try TableBench()
        bench.use { $0.listen(on: TableBench.port, connectionLimit: 1) }
        var client = TableClient(bench, address: 1)
        var next = TableClient(bench, address: 2)
        let id = try client.connect()

        bench.use { $0.release(id) }
        #expect(client.received().map(\.bits) == [[.finish, .acknowledge]])
        #expect(try !next.synchronize(), "its buffers are still in use")

        try client.send([.finish, .acknowledge], acknowledging: 1)
        #expect(client.received().map(\.bits) == [.acknowledge])
        _ = try next.connect()
    }

    @Test func aNewLimitKeepsTheConnectionsThatWait() throws {
        let bench = try TableBench()
        var first = TableClient(bench, address: 1)
        var second = TableClient(bench, address: 2)
        try first.establish()

        bench.use { $0.listen(on: TableBench.port, connectionLimit: 1) }
        #expect(try !second.synchronize())
        bench.use { $0.listen(on: TableBench.port, connectionLimit: 2) }
        #expect(try second.synchronize())
        #expect(bench.accept() != nil)
    }

    // MARK: - Stopping

    @Test func aPortThatStopsListeningKeepsOnlyWhatWasAccepted() throws {
        let bench = try TableBench()
        var accepted = TableClient(bench, address: 1)
        var waiting = TableClient(bench, address: 2)
        var halfOpen = TableClient(bench, address: 3)
        var other = TableClient(bench, address: 4, hostPort: Self.otherPort)
        bench.use { $0.listen(on: UInt16(Self.otherPort), connectionLimit: 1) }

        let id = try accepted.connect()
        try waiting.establish()
        try other.establish()
        #expect(try halfOpen.synchronize())
        bench.use { $0.stopListening(on: TableBench.port) }

        let resets = bench.drain()
        #expect(Set(resets.map(\.remoteAddress)) == [2, 3])
        #expect(resets.map(\.segment.bits) == [[.reset, .acknowledge], [.reset, .acknowledge]])
        #expect(bench.accept() == nil)
        #expect(bench.accept(on: Self.otherPort) != nil)

        try accepted.send(.acknowledge, [1])
        #expect(bench.read(id) == [1])
        let late = TableClient(bench, address: 5)
        try late.send(.synchronize, at: -1)
        #expect(late.received().map(\.bits) == [[.reset, .acknowledge]], "nobody listens there")
    }

    @Test func aPortThatListensAgainCountsWhatIsLeft() throws {
        let bench = try TableBench()
        var old = TableClient(bench, address: 1)
        let id = try old.connect()
        bench.use {
            $0.stopListening(on: TableBench.port)
            $0.listen(on: TableBench.port, connectionLimit: 2)
        }

        var client = TableClient(bench, address: 2)
        var late = TableClient(bench, address: 3)
        _ = try client.connect()
        #expect(try !late.synchronize())

        bench.use {
            $0.abort(id)
            $0.release(id)
        }
        #expect(old.received().map(\.bits) == [[.reset, .acknowledge]])
        _ = try late.connect()
    }
}
