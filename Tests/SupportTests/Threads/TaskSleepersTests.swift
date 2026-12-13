import Testing

@testable import Support

/// The clock's bookkeeping for sleeping tasks: entries come out when due, earliest first, and each
/// comes out once, whether the clock or a cancellation takes it.
@Suite struct TaskSleepersTests {
    @Test func entriesComeOutWhenDueAndNotBefore() {
        var sleepers = TaskSleepers<String>()
        _ = sleepers.file("late", untilTick: 9)
        _ = sleepers.file("early", untilTick: 3)
        _ = sleepers.file("also early", untilTick: 3)
        #expect(sleepers.nextDueTick == 3)

        let none = sleepers.takeDue(atTick: 2)
        #expect(none.isEmpty)
        let early = sleepers.takeDue(atTick: 5)
        #expect(early == ["early", "also early"])
        #expect(sleepers.nextDueTick == 9)
        let late = sleepers.takeDue(atTick: 100)
        #expect(late == ["late"])
        #expect(sleepers.count == 0)
        #expect(sleepers.nextDueTick == nil)
    }

    @Test func aRemovedEntryNeverComesDue() {
        var sleepers = TaskSleepers<String>()
        let cancelled = sleepers.file("cancelled", untilTick: 4)
        _ = sleepers.file("kept", untilTick: 4)

        let removed = sleepers.remove(cancelled)
        #expect(removed == "cancelled")
        let due = sleepers.takeDue(atTick: 4)
        #expect(due == ["kept"])
    }

    @Test func anEntryLeavesOnce() {
        var sleepers = TaskSleepers<String>()
        let id = sleepers.file("sleeper", untilTick: 1)

        let due = sleepers.takeDue(atTick: 1)
        #expect(due == ["sleeper"])
        let removedAfter = sleepers.remove(id)
        #expect(removedAfter == nil)
        let removedAgain = sleepers.remove(id)
        #expect(removedAgain == nil)
    }

    @Test func identitiesAreNotReused() {
        var sleepers = TaskSleepers<String>()
        let first = sleepers.file("first", untilTick: 1)
        _ = sleepers.takeDue(atTick: 1)
        let second = sleepers.file("second", untilTick: 1)

        #expect(first != second)
        let removed = sleepers.remove(first)
        #expect(removed == nil)
        #expect(sleepers.count == 1)
    }
}
