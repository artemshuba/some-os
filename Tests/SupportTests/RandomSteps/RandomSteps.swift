/// Random sequences of a model's steps, the same for the same seed, and the shortest that still goes wrong
/// in one that does.
enum RandomSteps<Model: StepModel> {
    /// A sequence that went wrong.
    struct Failure: CustomStringConvertible {
        /// The seed of the sequence it was found in.
        let seed: UInt64

        /// The steps, none of which can be left out.
        let steps: [Model.Step]

        /// What went wrong.
        let complaint: String

        var description: String {
            "seed \(seed): \(complaint), after \(steps.map { "\($0)" }.joined(separator: ", "))"
        }
    }

    /// Plays a sequence of `stepCount` steps for each of `seeds`; returns the first that goes wrong, shortened,
    /// or nil.
    static func firstFailure(ofSeeds seeds: ClosedRange<UInt64>, stepCount: Int) -> Failure? {
        for seed in seeds {
            var random = SplitMix(seed: seed)
            let steps = (0..<stepCount).map { _ in Model.randomStep(from: &random) }

            if complaint(playing: steps) != nil {
                return shortened(steps, seed: seed)
            }
        }

        return nil
    }

    /// Takes `steps` in a new model, and lets it settle; returns the first thing that went wrong, or nil.
    static func complaint(playing steps: [Model.Step]) -> String? {
        var model = Model()

        for step in steps {
            if let complaint = model.take(step) {
                return complaint
            }
        }

        return model.settle()
    }

    /// Leaves out runs of `steps`, which go wrong, half of all first, then shorter ones, until no step can be
    /// missed.
    private static func shortened(_ steps: [Model.Step], seed: UInt64) -> Failure? {
        var shortest = steps
        var count = max(1, steps.count / 2)

        while true {
            let isShorter = leaveOut(count, of: &shortest)

            if count == 1 && !isShorter {
                break
            }

            count = max(1, count / 2)
        }

        return complaint(playing: shortest).map { Failure(seed: seed, steps: shortest, complaint: $0) }
    }

    /// Tries to do without each run of `count` of `steps`, the last ones first; returns whether any was missed.
    private static func leaveOut(_ count: Int, of steps: inout [Model.Step]) -> Bool {
        var end = steps.count
        var isShorter = false

        while end > 0 {
            let start = max(0, end - count)
            var fewer = steps
            fewer.removeSubrange(start..<end)

            if complaint(playing: fewer) != nil {
                steps = fewer
                isShorter = true
            }

            end = start
        }

        return isShorter
    }
}
