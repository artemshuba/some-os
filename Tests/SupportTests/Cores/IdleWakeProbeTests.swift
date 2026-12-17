import Support
import Testing

/// A four-core boot can see a timer interrupt on a different peer on every attempt.
@Suite struct IdleWakeProbeTests {
    @Test func aTickOnAnotherPeerDoesNotStartTheMeasurement() throws {
        let target = try #require(CoreIndex(rawValue: 1))
        let second = try #require(CoreIndex(rawValue: 2))
        let third = try #require(CoreIndex(rawValue: 3))
        let waiting = target.bit | second.bit | third.bit

        for peer in [second, third, second] {
            let start = IdleWakeProbe.target(waiting: waiting, peerCount: 3) { $0 == peer }
            #expect(start == nil)
        }

        let start = IdleWakeProbe.target(waiting: waiting, peerCount: 3) { $0 == target }
        #expect(start == target)
    }

    @Test func allPeersMustHaveReturnedToTheirWait() throws {
        let first = try #require(CoreIndex(rawValue: 0))
        let last = try #require(CoreIndex(rawValue: CoreIndex.limit - 1))
        let partial = IdleWakeProbe.target(waiting: first.bit, peerCount: 2) { _ in true }
        let complete = IdleWakeProbe.target(waiting: first.bit | last.bit, peerCount: 2) { _ in true }

        #expect(partial == nil)
        #expect(complete == first)
    }

    @Test func onePeerMustTickEvenWhenItIsAlreadyWaiting() throws {
        let peer = try #require(CoreIndex(rawValue: 3))
        let before = IdleWakeProbe.target(waiting: peer.bit, peerCount: 1) { _ in false }
        let after = IdleWakeProbe.target(waiting: peer.bit, peerCount: 1) { _ in true }

        #expect(before == nil)
        #expect(after == peer)
    }
}
