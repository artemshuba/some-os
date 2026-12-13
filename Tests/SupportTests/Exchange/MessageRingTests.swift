import Testing

@testable import Support

/// The channel's queue: first in, first out, around its end, and refusing past its capacity.
@Suite struct MessageRingTests {
    @Test func messagesComeOutInTheOrderTheyWentIn() {
        var ring = MessageRing<Int>(capacity: 3)

        for value in 1...3 {
            let pushed = ring.push(value)
            #expect(pushed)
        }

        #expect(ring.isFull)
        #expect(ring.pop() == 1)
        #expect(ring.pop() == 2)
        #expect(ring.pop() == 3)
        #expect(ring.pop() == nil)
        #expect(ring.isEmpty)
    }

    @Test func aFullRingRefusesAndKeepsWhatItHolds() {
        var ring = MessageRing<Int>(capacity: 2)
        _ = ring.push(1)
        _ = ring.push(2)

        let pushed = ring.push(3)
        #expect(!pushed)
        #expect(ring.count == 2)
        #expect(ring.pop() == 1)
        #expect(ring.pop() == 2)
    }

    @Test func theRingWrapsAroundItsEnd() {
        var ring = MessageRing<Int>(capacity: 3)
        var received: [Int] = []

        for value in 1...10 {
            _ = ring.push(value)

            if ring.count == 2, let oldest = ring.pop() {
                received.append(oldest)
            }
        }

        while let rest = ring.pop() {
            received.append(rest)
        }

        #expect(received == Array(1...10))
    }
}
