import Support
import Testing

struct ConsoleChannelStateTests {
    /// A channel of `capacity` bytes with `writerCount` writers that holds `text`.
    private static func channel(
        ofCapacity capacity: Int,
        writerCount: Int = 1,
        holding text: String
    ) -> ConsoleChannelState<Int> {
        var state = ConsoleChannelState<Int>(capacity: capacity)

        for _ in 0..<writerCount {
            _ = state.openWriter()
        }

        _ = state.write(Array(text.utf8).span, from: 0)
        return state
    }

    @Test func randomUseLosesNoByteAndStrandsNoWriter() {
        let failure = RandomSteps<ConsoleChannelModel>.firstFailure(ofSeeds: 1...500, stepCount: 200)

        #expect(failure == nil, "\(failure.map { "\($0)" } ?? "")")
    }

    @Test func oneReadWakesEveryWriterThatWaits() {
        var state = Self.channel(ofCapacity: 4, writerCount: 2, holding: "....")
        state.waitForRoom(1)
        state.waitForRoom(2)
        let first = state.takeReady().waking
        let second = state.takeReady().waking

        #expect(first == [1, 2])
        #expect(second.isEmpty)
    }

    @Test func aReadThatMayShowNothingWakesNobody() {
        var state = Self.channel(ofCapacity: 4, holding: "ab")
        let (bytes, waking) = state.takeReady()

        #expect(bytes.isEmpty)
        #expect(waking.isEmpty)
    }

    @Test func aStopReachesAWriterThatIsNotTheFirstToWait() {
        var state = Self.channel(ofCapacity: 4, writerCount: 2, holding: "....")
        state.waitForRoom(1)
        state.waitForRoom(2)
        let first = state.interruptWriters()
        let second = state.interruptWriters()

        #expect(first == [1, 2])
        #expect(second.isEmpty)
    }

    @Test func onlyWholeLinesAreShownWhileThereIsRoom() {
        var state = Self.channel(ofCapacity: 8, holding: "ab\ncd")
        let first = state.takeReady().bytes
        let second = state.takeReady().bytes

        #expect(first == Array("ab\n".utf8))
        #expect(second.isEmpty)
    }

    @Test func aPromptIsShownWhileItsWriterAwaitsTheAnswer() {
        var state = Self.channel(ofCapacity: 32, holding: "line\nname? ")
        state.setAwaitsAnswer(true)
        let shown = state.takeReady().bytes
        state.setAwaitsAnswer(false)
        _ = state.write(Array("rest".utf8).span, from: 0)
        let afterwards = state.takeReady().bytes

        #expect(shown == Array("line\nname? ".utf8))
        #expect(afterwards.isEmpty)
    }

    @Test func aClosedChannelTakesNoWriterAndClosesOnce() {
        var state = ConsoleChannelState<Int>(capacity: 4)
        let closed = state.closeUnused()
        let closedAgain = state.closeUnused()
        let opened = state.openWriter()

        #expect(closed)
        #expect(!closedAgain)
        #expect(!opened)
        #expect(state.isFinished)
    }

    @Test func aChannelWithAWriterIsNotClosedAsUnused() {
        var state = Self.channel(ofCapacity: 4, holding: "")
        let closed = state.closeUnused()

        #expect(!closed)
        #expect(!state.isClosed)
    }
}
