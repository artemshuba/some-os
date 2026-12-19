import Support
import Testing

struct ConsoleInputStateTests {
    /// An input of `capacity` bytes with one reader that holds `text`.
    private static func input(ofCapacity capacity: Int = 128, holding text: String = "") -> ConsoleInputState<Int> {
        var state = ConsoleInputState<Int>(capacity: capacity)
        state.openReader()
        _ = state.deliver(Array(text.utf8))
        return state
    }

    @Test func aLineIsReadInPartsAndInOrder() {
        var state = Self.input(holding: "Ada\n")

        #expect(state.take(upTo: 3) == .bytes(Array("Ada".utf8)))
        #expect(state.take(upTo: 64) == .bytes([10]))
        #expect(state.take(upTo: 64) == .empty)
    }

    @Test func aDeliveryThatDoesNotFitChangesNothing() {
        var state = Self.input(ofCapacity: 4, holding: "abc")

        #expect(state.deliver([1, 2]) == nil)
        #expect(state.byteCount == 3)
        #expect(state.deliver([1]) == [])
        #expect(state.byteCount == 4)
    }

    @Test func aDeliveryWakesEveryReaderOnce() {
        var state = Self.input()
        state.waitForBytes(1)
        state.waitForBytes(2)

        #expect(state.deliver([7]) == [1, 2])
        #expect(state.deliver([8]) == [])
    }

    @Test func aLineIsWantedOnlyWhileAReaderWaitsWithNothingToRead() {
        var state = Self.input()
        #expect(!state.isWanted)

        state.waitForBytes(1)
        #expect(state.isWanted)

        _ = state.deliver([7])
        #expect(!state.isWanted)
    }

    @Test func theEndComesAfterTheBytesAndStays() {
        var state = Self.input(holding: "x")
        _ = state.close()

        #expect(state.deliver([7]) == nil)
        #expect(state.take(upTo: 8) == .bytes([UInt8(ascii: "x")]))
        #expect(state.take(upTo: 8) == .ended)
        #expect(state.take(upTo: 8) == .ended)
    }

    @Test func closingWakesTheReader() {
        var state = Self.input()
        state.waitForBytes(1)

        #expect(state.close() == [1])
        #expect(state.close() == [])
    }

    @Test func aDiscardedLineIsSaidOnceAfterTheBytesBeforeIt() {
        var state = Self.input(holding: "x")
        _ = state.discardLine()

        #expect(state.deliver([7]) == nil)
        #expect(state.take(upTo: 8) == .bytes([UInt8(ascii: "x")]))
        #expect(state.take(upTo: 8) == .lineDiscarded)
        #expect(state.take(upTo: 8) == .empty)
        #expect(state.deliver([7]) == [])
    }

    @Test func aDiscardedLineIsSaidBeforeTheEnd() {
        var state = Self.input()
        _ = state.discardLine()
        _ = state.close()

        #expect(state.take(upTo: 8) == .lineDiscarded)
        #expect(state.take(upTo: 8) == .ended)
    }

    @Test func anInterruptionWakesTheReaderAndTakesNothing() {
        var state = Self.input()
        state.waitForBytes(1)

        #expect(state.interruptReaders() == [1])
        #expect(state.interruptReaders() == [])
        #expect(state.take(upTo: 8) == .empty)
    }

    @Test func theLastReaderLeavesNothingBehind() {
        var state = Self.input(holding: "secret")
        #expect(!state.isAbandoned)

        state.closeReader()
        #expect(state.isAbandoned)
        #expect(state.byteCount == 0)
        #expect(state.deliver([7]) == nil)
    }

    @Test func anInputWhoseReaderIsYetToComeIsNotAbandoned() {
        let state = ConsoleInputState<Int>(capacity: 8)

        #expect(!state.isAbandoned)
    }
}
