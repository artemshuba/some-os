import Testing

@testable import Support

/// The event's bookkeeping: waiters woken first come first served, and a signal with nobody waiting
/// kept for the next wait, once.
@Suite struct WaitQueueTests {
    /// A thread with a name and nothing else.
    private final class FakeThread {
        let name: String

        init(_ name: String) {
            self.name = name
        }
    }

    @Test func aSignalBeforeAWaitIsKept() {
        var queue = WaitQueue<FakeThread>()
        let thread = FakeThread("thread")

        let woken1 = queue.signal()
        #expect(woken1 == nil)
        #expect(queue.hasPendingSignal)
        let blocks1 = queue.mustBlock(thread)
        #expect(!blocks1)
        #expect(!queue.hasPendingSignal)
        let blocks2 = queue.mustBlock(thread)
        #expect(blocks2)
    }

    @Test func signalsWithNobodyWaitingCountOnce() {
        var queue = WaitQueue<FakeThread>()
        let thread = FakeThread("thread")

        _ = queue.signal()
        _ = queue.signal()
        let blocks1 = queue.mustBlock(thread)
        #expect(!blocks1)
        let blocks2 = queue.mustBlock(thread)
        #expect(blocks2)
        #expect(queue.waiterCount == 1)
    }

    @Test func waitersAreWokenInTheOrderTheyWaited() {
        var queue = WaitQueue<FakeThread>()
        let first = FakeThread("first")
        let second = FakeThread("second")

        let blocks1 = queue.mustBlock(first)
        #expect(blocks1)
        let blocks2 = queue.mustBlock(second)
        #expect(blocks2)
        let woken1 = queue.signal()
        #expect(woken1 === first)
        let woken2 = queue.signal()
        #expect(woken2 === second)
        let woken3 = queue.signal()
        #expect(woken3 == nil)
        #expect(queue.hasPendingSignal)
    }
}
