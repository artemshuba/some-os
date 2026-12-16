import Testing

struct RandomStepsTests {
    /// Numbers of which a 7 after a 3 is wrong.
    private struct SevenAfterThree: StepModel {
        private var hasSeenThree = false

        static func randomStep(from random: inout SplitMix) -> Int {
            Int(random.next() % 10)
        }

        mutating func take(_ step: Int) -> String? {
            hasSeenThree = hasSeenThree || step == 3
            return hasSeenThree && step == 7 ? "a 7 after a 3" : nil
        }

        func settle() -> String? { nil }
    }

    /// Nothing is wrong with it until it settles with a 5 taken.
    private struct NoFiveAtTheEnd: StepModel {
        private var hasSeenFive = false

        static func randomStep(from random: inout SplitMix) -> Int {
            Int(random.next() % 10)
        }

        mutating func take(_ step: Int) -> String? {
            hasSeenFive = hasSeenFive || step == 5
            return nil
        }

        func settle() -> String? { hasSeenFive ? "a 5" : nil }
    }

    @Test func aFailureIsShortenedToTheStepsItNeeds() throws {
        let failure = try #require(RandomSteps<SevenAfterThree>.firstFailure(ofSeeds: 1...1, stepCount: 200))

        #expect(failure.steps == [3, 7])
        #expect(failure.description == "seed 1: a 7 after a 3, after 3, 7")
    }

    @Test func aFailureThatShowsOnlyAtTheEndIsFound() throws {
        let failure = try #require(RandomSteps<NoFiveAtTheEnd>.firstFailure(ofSeeds: 1...1, stepCount: 200))

        #expect(failure.steps == [5])
    }

    @Test func aSequenceInWhichNothingIsWrongIsNotAFailure() {
        #expect(RandomSteps<SevenAfterThree>.complaint(playing: [7, 7, 3, 4]) == nil)
    }
}
