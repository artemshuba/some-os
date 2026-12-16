import StoreTrace
import Testing

/// Long random use of a store, in which everything goes wrong that may.
@Suite struct TraceTests {
    /// Short traces, as many as fit into an ordinary run of the tests.
    @Test(arguments: 1...24 as ClosedRange<UInt64>)
    func aShortTraceGoesWell(_ seed: UInt64) async throws {
        _ = try await TraceRun.play(TraceRun.trace(ofSeed: seed, stepCount: 400))
    }

    /// The disk that says it keeps what it does not is found out, and by a few steps of many.
    @Test func aDiskThatForgetsIsFoundOut() async throws {
        var trace = TraceRun.trace(ofSeed: 1, stepCount: 300)
        trace.forgetsFlushes = true

        do throws(TraceCase.Failure) {
            try await trace.play()
            Issue.record("nothing was found")
        } catch {
            var shrinker = TraceShrinker(trace, error, for: .seconds(20))
            await shrinker.shrink()
            let shortest = shrinker.shortest
            #expect(shortest.steps.count <= 5 && shortest.steps.last?.kind == .losePower, "\(shortest.text)")
            #expect(TraceCase(shortest.text) == shortest)
        }
    }

    /// A long run, when it is asked for. The one of no chosen seeds has at least 100,000 steps, in which all happened
    /// that a trace is for.
    @Test(.enabled(if: TraceRun.directory != nil))
    func aLongRunGoesWell() async throws {
        let total = try await TraceRun.playAll()
        print("TRACE \(total.tally)\nTRACE \(total.faults)")

        guard !TraceRun.hasChosenSeeds else {
            return
        }

        #expect(total.tally.stepCount >= 100_000)

        for count in total.tally.counts + total.faults.counts {
            #expect(count > 0, "something never happened: \(total)")
        }
    }

    /// The one trace that a file holds, when it is named.
    @Test(.enabled(if: TraceRun.file != nil))
    func theTraceOfAFileGoesWell() async throws {
        let text = try String(contentsOf: try #require(TraceRun.file), encoding: .utf8)
        let outcome = try await TraceRun.play(try #require(TraceCase(text)))
        print("TRACE \(outcome)")
    }
}
