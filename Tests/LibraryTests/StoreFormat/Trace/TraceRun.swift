import Foundation
import StoreTrace
import Testing

/// Runs of traces: which there are, and what is left of one that goes wrong.
enum TraceRun {
    /// The environment's variable that asks for the long run, and says where to write what goes wrong.
    private static let directoryVariable = "SWIFTOS_STORE_TRACES"

    /// The variable that names the file of one trace.
    private static let fileVariable = "SWIFTOS_STORE_TRACE"

    /// The blocks of the stores: so few that room is short, and enough for older revisions to stay.
    private static let blockCounts = [1_024, 1_536, 4_096]

    /// How long a trace that goes wrong is shortened: in a long run, and in an ordinary one.
    private static let longShrinkDuration = Duration.seconds(120), shrinkDuration = Duration.seconds(15)

    /// The steps of each trace of a long run.
    private static let longStepCount = 2_500

    /// The seeds of a long run when none are named.
    private static let usualSeeds: ClosedRange<UInt64> = 1...40

    /// The blocks of the store that the replayer does its traces on, how many those are, and the steps of each.
    static let replayedBlockCount = 1_280, replayedCount = 4
    private static let replayedStepCount = 300

    /// The variable that names the first and the last seed of a long run, with a - between them.
    private static let seedsVariable = "SWIFTOS_STORE_SEEDS"

    /// The seeds of the long run.
    private static var seeds: ClosedRange<UInt64> {
        let text = ProcessInfo.processInfo.environment[seedsVariable] ?? ""
        let ends = text.split(separator: "-").compactMap { UInt64($0) }
        return ends.count == 2 && ends[0] <= ends[1] ? ends[0]...ends[1] : usualSeeds
    }

    /// Whether the long run is of other seeds than the usual ones.
    static var hasChosenSeeds: Bool { seeds != usualSeeds }

    /// Where to write what goes wrong; nil when no long run was asked for.
    static var directory: URL? {
        ProcessInfo.processInfo.environment[directoryVariable].map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    /// The file of the trace to run; nil when none was named.
    static var file: URL? {
        ProcessInfo.processInfo.environment[fileVariable].map { URL(filePath: $0) }
    }

    /// The trace of `seed`, which also chooses its store.
    static func trace(ofSeed seed: UInt64, stepCount: Int) -> TraceCase {
        TraceCase(
            seed: seed, stepCount: stepCount, blockCount: blockCounts[Int(seed) % blockCounts.count],
            hasSmallLimits: seed.isMultiple(of: 2))
    }

    /// The trace `number` of the replayer: what clients do, as nothing else is its to do.
    static func replayedTrace(_ number: Int) -> TraceCase {
        var generator = TraceGenerator(seed: UInt64(number), mix: .clients)
        return TraceCase(
            blockCount: replayedBlockCount, hasSmallLimits: false, steps: generator.steps(replayedStepCount))
    }

    /// Has `trace` happen, and when it goes wrong shortens it and records that. In a long run it lies in the file
    /// `name` before it starts, as a library that traps ends the tests.
    static func play(_ trace: TraceCase, as name: String? = nil) async throws -> TraceCase.Outcome {
        let file = name.flatMap { directory?.appending(path: $0) }
        try file.map { try trace.text.write(to: $0, atomically: true, encoding: .utf8) }

        do throws(TraceCase.Failure) {
            let outcome = try await trace.play()
            try? file.map { try FileManager.default.removeItem(at: $0) }
            return outcome
        } catch {
            var shrinker = TraceShrinker(trace, error, for: directory == nil ? shrinkDuration : longShrinkDuration)
            await shrinker.shrink()
            let text = "# \(shrinker.failure.text)\n" + shrinker.shortest.text
            try? file.map { try text.write(to: $0, atomically: true, encoding: .utf8) }
            Issue.record("after \(error.stepCount) steps: \(error.text)\n\(text)")
            throw error
        }
    }

    /// Has the traces of all ``seeds`` happen, side by side, and returns what happened in all that went well.
    static func playAll() async throws -> TraceCase.Outcome {
        try await withThrowingTaskGroup(of: TraceCase.Outcome?.self) { group in
            for seed in seeds {
                group.addTask {
                    try? await play(trace(ofSeed: seed, stepCount: longStepCount), as: "trace-\(seed).txt")
                }
            }

            var total = TraceCase.Outcome()

            for try await case let outcome? in group {
                total.tally.add(outcome.tally)
                total.faults.add(outcome.faults)
            }

            return total
        }
    }
}
