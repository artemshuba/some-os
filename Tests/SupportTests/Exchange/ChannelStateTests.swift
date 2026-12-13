import Testing

@testable import Support

/// A channel's bookkeeping: what a send and a receive find, who is woken when, and what closing
/// either end does to the other and to the waiting tasks.
@Suite struct ChannelStateTests {
    private let pinger = SlotHolder.domain(1)
    private let ponger = SlotHolder.domain(2)

    @Test func aSendWakesTheReceiverWaitingLongest() {
        var channel = ChannelState<Int, String>(capacity: 2)
        channel.waitToReceive(ChannelWaiter(id: 1, holder: ponger, waiter: "first"))
        channel.waitToReceive(ChannelWaiter(id: 2, holder: ponger, waiter: "second"))

        guard case .sent(let woken) = channel.send(5) else {
            Issue.record("a send into room is queued")
            return
        }

        #expect(woken == "first")
        #expect(channel.waiterCount == 1)
    }

    @Test func aFullChannelRefusesAndAReceiveWakesAWaitingSender() {
        var channel = ChannelState<Int, String>(capacity: 1)
        _ = channel.send(1)

        guard case .full = channel.send(2) else {
            Issue.record("a send into a full channel is refused")
            return
        }

        channel.waitToSend(ChannelWaiter(id: 1, holder: pinger, waiter: "sender"))

        guard case .received(let message, let woken) = channel.receive() else {
            Issue.record("a queued message is received")
            return
        }

        #expect(message == 1)
        #expect(woken == "sender")
    }

    @Test func anEmptyChannelIsClosedOnlyOnceTheLastSenderIsGone() {
        var channel = ChannelState<Int, String>(capacity: 2)
        channel.addSender()
        _ = channel.send(9)
        channel.waitToReceive(ChannelWaiter(id: 1, holder: ponger, waiter: "receiver"))

        let wokenByFirst = channel.removeSender()
        #expect(wokenByFirst.isEmpty)

        let wokenByLast = channel.removeSender()
        #expect(wokenByLast == ["receiver"])

        guard case .received(let message, _) = channel.receive() else {
            Issue.record("a message sent before the last sender left is still received")
            return
        }

        #expect(message == 9)

        guard case .closed = channel.receive() else {
            Issue.record("an empty channel with no sender is closed")
            return
        }
    }

    @Test func closingTheReceiverHandsBackTheMessagesAndWakesTheSenders() {
        var channel = ChannelState<Int, String>(capacity: 2)
        _ = channel.send(1)
        _ = channel.send(2)
        channel.waitToSend(ChannelWaiter(id: 1, holder: pinger, waiter: "sender"))

        let closing = channel.closeReceiver()
        #expect(closing.undelivered == [1, 2])
        #expect(closing.waking == ["sender"])
        #expect(channel.messageCount == 0)

        guard case .closed = channel.send(3) else {
            Issue.record("a send with no receiver is refused as closed")
            return
        }
    }

    @Test func aCancelledWaiterIsTakenOutOnce() {
        var channel = ChannelState<Int, String>(capacity: 1)
        channel.waitToReceive(ChannelWaiter(id: 4, holder: ponger, waiter: "receiver"))

        #expect(channel.cancelWait(id: 4) == "receiver")
        #expect(channel.cancelWait(id: 4) == nil)
        #expect(channel.waiterCount == 0)
    }

    @Test func anEndedHoldersWaitersAreDroppedAndNobodyElses() {
        var channel = ChannelState<Int, String>(capacity: 1)
        _ = channel.send(1)
        channel.waitToSend(ChannelWaiter(id: 1, holder: pinger, waiter: "pinger"))
        channel.waitToSend(ChannelWaiter(id: 2, holder: ponger, waiter: "ponger"))

        #expect(channel.dropWaiters(heldBy: pinger) == 1)

        guard case .received(_, let woken) = channel.receive() else {
            Issue.record("a queued message is received")
            return
        }

        #expect(woken == "ponger")
    }
}
