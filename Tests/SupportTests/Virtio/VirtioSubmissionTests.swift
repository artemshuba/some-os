import Support
import Testing

struct VirtioSubmissionTests {
    private func request(_ number: UInt64, queue: Int) -> VirtioSubmission<UInt64> {
        VirtioSubmission(
            number: number, queue: queue, head: 0, buffers: number, writableByteCount: queue == 0 ? 4096 : 0)
    }

    @Test func equalHeadsBelongToDifferentQueues() {
        let rx = request(1, queue: 0)
        let tx = request(2, queue: 1)

        #expect(rx.owns(queue: 0, head: 0))
        #expect(!rx.owns(queue: 1, head: 0))
        #expect(!tx.owns(queue: 0, head: 0))
        #expect(tx.owns(queue: 1, head: 0))
    }

    @Test func aReusedHeadCannotReplaceAnUncollectedResult() {
        var old = request(1, queue: 0)
        old.complete(written: 72)
        let next = request(2, queue: 0)

        #expect(!old.owns(queue: 0, head: 0))
        #expect(next.owns(queue: 0, head: 0))
        #expect(old.number != next.number)
        #expect(old.writtenByteCount == 72)
        #expect(next.writtenByteCount == nil)
    }

    @Test func earlyCompletionWakesWaitersEvenBeforeInterruptDelivery() {
        var line = DeviceLineState<Int>()
        _ = line.arm()
        _ = line.wait(ChannelWaiter(id: 1, holder: .domain(1), waiter: 1))
        _ = line.wait(ChannelWaiter(id: 2, holder: .domain(1), waiter: 2))
        let woken = line.takeWaiters()
        let later = line.deliver()

        #expect(woken == [1, 2])
        #expect(later.isEmpty)
        #expect(line.waiterCount == 0)
    }

    @Test func aPeerCompletingBetweenCollectAndWaitDoesNotStrandTheTransmitter() {
        var tx = request(42, queue: 1)
        let before = tx.needsWait(for: 42)
        tx.complete(written: 0)
        let next = request(43, queue: 1)

        #expect(before)
        #expect(!tx.needsWait(for: 42))
        #expect(!next.needsWait(for: 42))
        #expect(next.needsWait(for: 43))
    }

    @Test func zeroByteTransmitCompletesInEitherOrder() throws {
        for order in [[0, 1], [1, 0]] {
            var requests = [request(1, queue: 0), request(2, queue: 1)]
            for index in order {
                let match = requests.firstIndex { $0.owns(queue: index, head: 0) }
                let position = try #require(match)
                requests[position].complete(written: index == 0 ? 72 : 0)
            }

            #expect(requests[0].writtenByteCount == 72)
            #expect(requests[1].writtenByteCount == 0)
            #expect(!requests[1].owns(queue: 1, head: 0))
        }
    }
}
