import StoreTrace

@testable import StoreFormat

/// A trace and the store it runs on: all that has to be known to have the same happen again.
struct TraceCase: Equatable {
    /// Where a trace went wrong.
    struct Failure: Error {
        /// How many steps were done by then, the one that went wrong the last of them.
        let stepCount: Int

        /// What was wrong.
        let text: String
    }

    /// What happened in a trace that went well.
    struct Outcome {
        /// How much the clients did.
        var tally = TraceTally()

        /// What went wrong on the way.
        var faults = TraceFaults.Counts()
    }

    /// What makes the line that says how the store is, before the steps.
    private static let storeMark = "store"

    /// The blocks of the store.
    let blockCount: Int

    /// Whether cycles and scrubs have as little memory as there can be.
    let hasSmallLimits: Bool

    /// Whether the disk lies: it says that it keeps what it was told to flush, and does not.
    var forgetsFlushes = false

    /// The steps.
    var steps: [TraceStep]

    /// How many steps go by from one look at all that is reached to the next, which takes longer than a step.
    private static let checkInterval = 4

    /// The case as text, a line for the store and one for each step.
    var text: String {
        let store = "\(Self.storeMark) \(blockCount) \(hasSmallLimits) \(forgetsFlushes)"
        let lines = steps.map { "\($0.kind) \($0.session) \($0.first) \($0.second)" }
        return ([store] + lines).joined(separator: "\n") + "\n"
    }

    /// The trace of `seed`, `stepCount` steps long.
    init(seed: UInt64, stepCount: Int, blockCount: Int, hasSmallLimits: Bool) {
        var generator = TraceGenerator(seed: seed, mix: .everything)
        self.init(blockCount: blockCount, hasSmallLimits: hasSmallLimits, steps: generator.steps(stepCount))
    }

    /// The trace `steps` on a store of `blockCount` blocks.
    init(blockCount: Int, hasSmallLimits: Bool, forgetsFlushes: Bool = false, steps: [TraceStep]) {
        self.blockCount = blockCount
        self.hasSmallLimits = hasSmallLimits
        self.forgetsFlushes = forgetsFlushes
        self.steps = steps
    }

    /// The case that `text` is, in which lines that start with a # say nothing; nil when it is none.
    init?(_ text: String) {
        var lines = text.split(separator: "\n").filter { !$0.hasPrefix("#") }.map { $0.split(separator: " ") }[...]

        guard let store = lines.popFirst(), store.count == 4, store[0] == Self.storeMark,
            let blockCount = Int(store[1]),
            let hasSmallLimits = Bool(String(store[2])), let forgetsFlushes = Bool(String(store[3]))
        else {
            return nil
        }

        var steps: [TraceStep] = []

        for line in lines {
            guard line.count == 4, let kind = TraceStep.Kind.allCases.first(where: { "\($0)" == line[0] }),
                let session = UInt8(line[1]), let first = UInt16(line[2]), let second = UInt32(line[3])
            else {
                return nil
            }

            steps.append(TraceStep(kind, session: session, first, second))
        }

        self.init(
            blockCount: blockCount, hasSmallLimits: hasSmallLimits, forgetsFlushes: forgetsFlushes, steps: steps)
    }

    /// Has all of it happen, on a store that is made for it, and everything checked at the end.
    @discardableResult
    func play() async throws(Failure) -> Outcome {
        var runner: TraceRunner<EngineTarget>

        do throws(StoreFailure) {
            let limits = hasSmallLimits ? StoreEngine<SimulatedMedium>.smallLimits : ReclaimLimits()
            runner = TraceRunner(
                on: try await EngineTarget(
                    on: .marked(blockCount: blockCount), limits: limits,
                    faults: TraceFaults(forgetsFlushes: forgetsFlushes)))
        } catch {
            throw Failure(stepCount: 0, text: "no store is made: \(error)")
        }

        for (index, step) in steps.enumerated() {
            do throws(TraceInterruption) {
                runner.target.faults.startStep(on: runner.target.disk)
                try await runner.perform(step)

                if index.isMultiple(of: Self.checkInterval) || step.kind == .reclaim {
                    runner.target.faults.endRefusal(on: runner.target.disk)
                    try await runner.target.checkNothingReachedIsFree()
                }
            } catch {
                throw Failure(stepCount: index + 1, text: Self.text(of: error))
            }
        }

        do throws(TraceInterruption) {
            runner.target.faults.startStep(on: runner.target.disk)
            runner.target.faults.endRefusal(on: runner.target.disk)
            try await runner.finish()
        } catch {
            throw Failure(stepCount: steps.count, text: Self.text(of: error))
        }

        return Outcome(tally: runner.tally, faults: runner.target.faults.counts)
    }

    /// What `interruption` says is wrong.
    private static func text(of interruption: TraceInterruption) -> String {
        guard case .wrong(let text) = interruption else {
            return "\(interruption)"
        }

        return text
    }
}
