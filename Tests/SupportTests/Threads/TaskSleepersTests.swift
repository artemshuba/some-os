import Testing

@testable import Support

/// The clock's bookkeeping for sleeping tasks: entries come out when due, earliest first, and each
/// comes out once, whether the clock or a cancellation takes it.
@Suite struct TaskSleepersTests {
    @Test func entriesComeOutWhenDueAndNotBefore() {
        var sleepers = TaskSleepers<String>()
        _ = sleepers.file("late", until: 9)
        _ = sleepers.file("early", until: 3)
        _ = sleepers.file("also early", until: 3)
        #expect(sleepers.nextDue == 3)

        let none = sleepers.takeDue(at: 2)
        #expect(none.isEmpty)
        let early = sleepers.takeDue(at: 5)
        #expect(early == ["early", "also early"])
        #expect(sleepers.nextDue == 9)
        let late = sleepers.takeDue(at: 100)
        #expect(late == ["late"])
        #expect(sleepers.count == 0)
        #expect(sleepers.nextDue == nil)
    }

    @Test func aRemovedEntryNeverComesDue() {
        var sleepers = TaskSleepers<String>()
        let cancelled = sleepers.file("cancelled", until: 4)
        _ = sleepers.file("kept", until: 4)

        let removed = sleepers.remove(cancelled)
        #expect(removed == "cancelled")
        let due = sleepers.takeDue(at: 4)
        #expect(due == ["kept"])
    }

    @Test func anEntryLeavesOnce() {
        var sleepers = TaskSleepers<String>()
        let id = sleepers.file("sleeper", until: 1)

        let due = sleepers.takeDue(at: 1)
        #expect(due == ["sleeper"])
        let removedAfter = sleepers.remove(id)
        #expect(removedAfter == nil)
        let removedAgain = sleepers.remove(id)
        #expect(removedAgain == nil)
    }

    @Test func everyNamedEntryLeavesAndTheRestStayInOrder() {
        var sleepers = TaskSleepers<String>()
        sleepers.file("b late", until: 9)
        sleepers.file("a late", until: 8)
        sleepers.file("b early", until: 2)
        sleepers.file("a early", until: 3)

        let left = sleepers.removeAll { $0.hasPrefix("b") }
        #expect(left == ["b early", "b late"])
        #expect(sleepers.nextDue == 3)

        let leftAgain = sleepers.removeAll { $0.hasPrefix("b") }
        #expect(leftAgain.isEmpty)
        let due = sleepers.takeDue(at: 100)
        #expect(due == ["a early", "a late"])
    }

    @Test func takingOneMatchingWaitLeavesOnlyTheOthers() {
        var sleepers = TaskSleepers<Int>()
        sleepers.file(2, until: 20)
        sleepers.file(1, until: 10)
        sleepers.file(3, until: 20)
        var budget = 1

        let taken = sleepers.removeAll { _ in
            guard budget > 0 else { return false }
            budget -= 1
            return true
        }

        #expect(taken == [1])
        let due = sleepers.takeDue(at: 20)
        #expect(due == [2, 3])
    }

    @Test func identitiesAreNotReused() {
        var sleepers = TaskSleepers<String>()
        let first = sleepers.file("first", until: 1)
        _ = sleepers.takeDue(at: 1)
        let second = sleepers.file("second", until: 1)

        #expect(first != second)
        let removed = sleepers.remove(first)
        #expect(removed == nil)
        #expect(sleepers.count == 1)
    }
}
