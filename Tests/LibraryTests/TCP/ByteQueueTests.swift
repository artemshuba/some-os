import Testing

@testable import TCP

struct ByteQueueTests {
    private static func contents(of queue: ByteQueue, from offset: Int = 0) -> [UInt8] {
        var bytes = [UInt8](repeating: 0xee, count: queue.count - offset)
        var span = bytes.mutableSpan
        queue.copy(from: offset, count: queue.count - offset, into: &span, at: 0)
        return bytes
    }

    @Test func bytesComeOutInTheOrderTheyWentInWhereverTheQueueStarts() {
        for start in 0..<5 {
            var queue = ByteQueue(capacity: 5)
            #expect(queue.append([UInt8](repeating: 9, count: start).span) == start)
            queue.removeFirst(start)

            #expect(queue.append(([1, 2, 3, 4, 5, 6] as [UInt8]).span) == 5, "there is room for five")
            #expect(Self.contents(of: queue) == [1, 2, 3, 4, 5], "started at \(start)")

            queue.removeFirst(2)
            #expect(queue.freeCount == 2)
            #expect(queue.append(([7] as [UInt8]).span) == 1)
            #expect(Self.contents(of: queue, from: 1) == [4, 5, 7])
        }
    }

    @Test func aWholeQueueCanBeDropped() {
        var queue = ByteQueue(capacity: 3)
        _ = queue.append(([1, 2, 3] as [UInt8]).span)
        queue.removeFirst(3)

        #expect(queue.count == 0)
        #expect(queue.append(([4, 5, 6] as [UInt8]).span) == 3)
        #expect(Self.contents(of: queue) == [4, 5, 6])
    }
}
