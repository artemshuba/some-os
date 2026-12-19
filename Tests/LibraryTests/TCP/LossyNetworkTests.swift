import TCP
import Testing

/// Whole exchanges over a network that loses, repeats and reorders segments.
struct LossyNetworkTests {
    private static let streams = [SampleSegment.data(120_000), SampleSegment.data(70_000, from: 99)]

    /// Runs an exchange, and checks that both streams arrive whole and both sides know.
    private static func run(
        _ faults: NetworkModel.Faults, readInterval: UInt64 = 0, seed: UInt64
    ) throws -> NetworkModel {
        var network = try NetworkModel(streams: streams, faults: faults, readInterval: readInterval, seed: seed)
        try network.run()
        let received = network.received

        #expect(received[1] == streams[0], "seed \(seed)")
        #expect(received[0] == streams[1], "seed \(seed)")
        #expect(network.endings == [.finished, .finished], "seed \(seed)")
        #expect((network.lostCount > 0) == (faults.lost > 0), "seed \(seed)")

        return network
    }

    @Test func aGoodNetworkCarriesNothingTwice() throws {
        let network = try Self.run(.init(), seed: 1)

        // 83 and 48 full segments, and a few short ones where the window or the buffer ends.
        #expect(network.dataSegmentCount < 160)
        #expect(network.dataSegmentCount >= 131)
    }

    @Test(arguments: 1...40 as ClosedRange<UInt64>)
    func lossesAreRepaired(seed: UInt64) throws {
        _ = try Self.run(.init(lost: 50), seed: seed)
    }

    @Test(arguments: 1...20 as ClosedRange<UInt64>)
    func repetitionAndReorderingChangeNothing(seed: UInt64) throws {
        _ = try Self.run(.init(repeated: 200, late: 300), seed: seed)
    }

    @Test(arguments: 1...40 as ClosedRange<UInt64>)
    func everythingAtOnceIsRepaired(seed: UInt64) throws {
        _ = try Self.run(.init(lost: 100, repeated: 100, late: 200), seed: seed)
    }

    /// The window closes, and word of its opening may be lost.
    @Test(arguments: 1...20 as ClosedRange<UInt64>)
    func aSlowReaderLosesNothing(seed: UInt64) throws {
        _ = try Self.run(.init(lost: 80, repeated: 50, late: 100), readInterval: 700_000_000, seed: seed)
    }

    /// Duplicates of an acknowledgment repair a single loss long before the timer would.
    @Test func aRareLossCostsLittleTime() throws {
        let good = try Self.run(.init(), seed: 3).elapsed
        let bad = try Self.run(.init(lost: 10), seed: 3).elapsed

        #expect(bad < good + 10_000_000_000)
    }
}
