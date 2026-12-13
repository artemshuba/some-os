import Support
import Testing

struct RestartBudgetTests {
    /// What `budget` answers to a restart at each of `ticks`, in order.
    private static func answers(of budget: RestartBudget, atTicks ticks: [UInt64]) -> [Bool] {
        var budget = budget
        return ticks.map { budget.allowsRestart(atTick: $0) }
    }

    @Test func theLimitIsAllowedInOneTick() {
        let budget = RestartBudget(limit: 3, windowTicks: 100)

        #expect(Self.answers(of: budget, atTicks: [10, 10, 10, 10]) == [true, true, true, false])
    }

    @Test func aRefusalCountsNothing() {
        let budget = RestartBudget(limit: 1, windowTicks: 100)

        #expect(Self.answers(of: budget, atTicks: [0, 50, 100]) == [true, false, true])
    }

    @Test func aRestartLeavesTheWindowAfterItsTicks() {
        let budget = RestartBudget(limit: 3, windowTicks: 100)
        let ticks: [UInt64] = [0, 40, 80, 99, 100, 139, 140]

        #expect(Self.answers(of: budget, atTicks: ticks) == [true, true, true, false, true, false, true])
    }

    @Test func aZeroLimitAllowsNone() {
        let budget = RestartBudget(limit: 0, windowTicks: 100)

        #expect(Self.answers(of: budget, atTicks: [0]) == [false])
    }
}
