import Support
import Testing

struct SupervisionStateTests {
    /// The state of a supervisor that may restart `limit` times at one tick.
    private static func state(allowingRestarts limit: Int) -> SupervisionState {
        SupervisionState(budget: RestartBudget(limit: limit, windowTicks: 10))
    }

    @Test func randomLivesEndAsTheModelSays() {
        let failure = RandomSteps<SupervisionModel>.firstFailure(ofSeeds: 1...2000, stepCount: 60)

        #expect(failure == nil, "\(failure.map { "\($0)" } ?? "")")
    }

    @Test func aFaultAfterAStopStartsNoOtherLife() {
        var state = Self.state(allowingRestarts: 3)
        state.askToStop()
        let next = state.nextStep(afterFault: true, atTick: 0)

        #expect(next == .letGo)
    }

    @Test func aFaultAfterAStopIsNotGivenUpOn() {
        var state = Self.state(allowingRestarts: 0)
        state.askToStop()
        let next = state.nextStep(afterFault: true, atTick: 0)

        #expect(next == .letGo)
    }

    @Test func aFaultPastTheBudgetIsGivenUpOn() {
        var state = Self.state(allowingRestarts: 1)
        let first = state.nextStep(afterFault: true, atTick: 0)
        let second = state.nextStep(afterFault: true, atTick: 0)

        #expect(first == .startNextLife)
        #expect(second == .giveUp)
    }

    @Test func aLifeThatFinishedIsTheLast() {
        var state = Self.state(allowingRestarts: 3)
        let next = state.nextStep(afterFault: false, atTick: 0)

        #expect(next == .letGo)
    }
}
