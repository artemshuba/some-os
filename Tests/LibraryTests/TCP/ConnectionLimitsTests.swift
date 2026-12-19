import TCP
import Testing

struct ConnectionLimitsTests {
    @Test func limitsThatContradictEachOtherAreRefused() {
        #expect(ConnectionLimits() != nil)
        #expect(ConnectionLimits(segmentByteCount: 0) == nil)
        #expect(ConnectionLimits(segmentByteCount: 5841) == nil, "a segment no window takes")
        #expect(ConnectionLimits(receiveCapacity: 5839) == nil, "a window without room behind it")
        #expect(ConnectionLimits(receiveCapacity: 70_000, windowByteCount: 65_536) == nil, "a window past its field")
        #expect(ConnectionLimits(receiveCapacity: 70_000, windowByteCount: 65_535) != nil)
        #expect(ConnectionLimits(sendCapacity: 0) == nil)
        #expect(ConnectionLimits(acknowledgmentDelayNanoseconds: 500_000_001) == nil)
        #expect(ConnectionLimits(timeWaitNanoseconds: 0) == nil)
    }

    @Test func anOutputBufferHoldsTheLargestSegment() throws {
        #expect(try #require(ConnectionLimits()).outputByteCount == 1480)
        #expect(try #require(ConnectionLimits(segmentByteCount: 1)).outputByteCount == 24, "a SYN with its option")
    }
}
