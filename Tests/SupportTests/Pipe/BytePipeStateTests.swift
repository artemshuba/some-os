import Support
import Testing

struct BytePipeStateTests {
    /// A pipe of `capacity` bytes with one holder at each end that holds `bytes`.
    private static func pipe(ofCapacity capacity: Int = 8, holding bytes: [UInt8] = []) -> BytePipeState<Int> {
        var state = BytePipeState<Int>(capacity: capacity)
        state.openReader()
        state.openWriter()
        _ = state.write(bytes.span, from: 0)
        return state
    }

    @Test func bytesAreReadAtOnceInPartsAndInOrder() {
        var state = Self.pipe(holding: [1, 2, 3])

        #expect(state.read(upTo: 2).reading == .bytes([1, 2]))
        #expect(state.read(upTo: 64).reading == .bytes([3]))
        #expect(state.read(upTo: 64).reading == .empty)
    }

    @Test func aWriteTakesWhatFitsAndGoesOnFromThere() {
        var state = Self.pipe(ofCapacity: 4)
        let bytes: [UInt8] = [1, 2, 3, 4, 5, 6]

        #expect(state.write(bytes.span, from: 0).count == 4)
        #expect(state.write(bytes.span, from: 4).count == 0)
        #expect(state.read(upTo: 3).reading == .bytes([1, 2, 3]))
        #expect(state.write(bytes.span, from: 4).count == 2)
        #expect(state.read(upTo: 64).reading == .bytes([4, 5, 6]))
    }

    /// Writes and reads of lengths that share no factor with the capacity, so that every place of the ring
    /// starts and ends a run.
    @Test func theRingKeepsTheOrderWhereverARunStarts() {
        var state = Self.pipe(ofCapacity: 7)
        var written: [UInt8] = []
        var read: [UInt8] = []
        var next: UInt8 = 0

        for _ in 0..<100 {
            let chunk = (0..<5).map { next &+ $0 }
            let count = state.write(chunk.span, from: 0).count
            written += chunk[..<count]
            next &+= UInt8(count)

            if case .bytes(let bytes) = state.read(upTo: 3).reading {
                read += bytes
            }
        }

        while case .bytes(let bytes) = state.read(upTo: 3).reading {
            read += bytes
        }

        #expect(written.count > 7 * 10)
        #expect(read == written)
    }

    @Test func aWriteWakesEveryReaderOnceAndOnlyWhenItAddedSomething() {
        var state = Self.pipe(ofCapacity: 1)
        let bytes: [UInt8] = [1, 2]
        state.waitForBytes(1)
        state.waitForBytes(2)

        #expect(state.write(bytes.span, from: 0).waking == [1, 2])
        state.waitForBytes(3)
        #expect(state.write(bytes.span, from: 1).waking == [])
        #expect(state.interruptReaders() == [3])
    }

    @Test func aReadWakesEveryWriterOnceAndOnlyWhenItTookSomething() {
        var state = Self.pipe(holding: [1])
        state.waitForRoom(1)
        state.waitForRoom(2)

        #expect(state.read(upTo: 1).waking == [1, 2])
        state.waitForRoom(3)
        #expect(state.read(upTo: 1).waking == [])
        #expect(state.interruptWriters() == [3])
    }

    @Test func theEndComesAfterTheBytesAndStays() {
        var state = Self.pipe(holding: [1])
        state.waitForBytes(7)

        #expect(state.closeWriter() == [7])
        #expect(state.read(upTo: 8).reading == .bytes([1]))
        #expect(state.read(upTo: 8).reading == .ended)
        #expect(state.read(upTo: 8).reading == .ended)
    }

    @Test func aLostReaderWakesTheWritersAndLeavesNothing() {
        var state = Self.pipe(holding: [1, 2])
        let bytes: [UInt8] = [3]
        state.waitForRoom(7)
        #expect(!state.isReaderGone)

        #expect(state.closeReader() == [7])
        #expect(state.isReaderGone)
        #expect(state.byteCount == 0)
        #expect(state.write(bytes.span, from: 0).count == 0)
        #expect(state.byteCount == 0)
    }

    @Test func anEndIsGoneOnlyWithItsLastHolder() {
        var state = Self.pipe()
        state.openWriter()
        state.openReader()
        state.waitForBytes(1)
        state.waitForRoom(2)

        #expect(state.closeWriter() == [])
        #expect(state.closeReader() == [])
        #expect(!state.isReaderGone)
        #expect(state.read(upTo: 1).reading == .empty)

        #expect(state.closeWriter() == [1])
        #expect(state.closeReader() == [2])
    }

    /// The ends are handed out one after the other, so each may look before the other is there.
    @Test func anEndNobodyReachedYetIsNotGone() {
        var state = BytePipeState<Int>(capacity: 4)
        let bytes: [UInt8] = [1]

        #expect(!state.isReaderGone)
        state.openWriter()
        #expect(state.write(bytes.span, from: 0).count == 1)
        #expect(state.read(upTo: 4).reading == .bytes([1]))
        #expect(state.read(upTo: 4).reading == .empty)
    }

    @Test func theWriterMayLeaveBeforeTheReaderComes() {
        var state = BytePipeState<Int>(capacity: 4)
        let bytes: [UInt8] = [1]
        state.openWriter()
        _ = state.write(bytes.span, from: 0)

        #expect(state.closeWriter() == [])
        state.openReader()
        #expect(state.read(upTo: 4).reading == .bytes([1]))
        #expect(state.read(upTo: 4).reading == .ended)
    }

    @Test func anInterruptionWakesOneEndAndChangesNothing() {
        var state = Self.pipe(holding: [1])
        state.waitForRoom(1)
        state.waitForBytes(2)

        #expect(state.interruptWriters() == [1])
        #expect(state.interruptWriters() == [])
        #expect(state.interruptReaders() == [2])
        #expect(state.read(upTo: 4).reading == .bytes([1]))
    }
}
