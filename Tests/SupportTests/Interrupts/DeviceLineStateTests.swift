import Support
import Testing

struct DeviceLineStateTests {
    @Test func aRetryBeforeDeliveryDoesNotEnableTheLineTwice() {
        var line = DeviceLineState.idle
        let first = line.arm()

        let retry = line.arm()

        #expect(first)
        #expect(!retry)
        #expect(line == .armed)
    }

    @Test func aRetryAfterDeliveryTakesTheInterruptWithoutEnablingTheLine() {
        var line = DeviceLineState.armed
        let delivered = line.deliver()

        let retry = line.arm()
        let taken = line.take()
        let takenAgain = line.take()

        #expect(delivered)
        #expect(!retry)
        #expect(taken)
        #expect(!takenAgain)
        #expect(line == .idle)
    }

    @Test func anEarlyPollLeavesTheLineArmedAndADuplicateDeliveryLeavesItFired() {
        var line = DeviceLineState.armed

        let early = line.take()
        let delivered = line.deliver()
        let duplicate = line.deliver()

        #expect(!early)
        #expect(delivered)
        #expect(!duplicate)
        #expect(line == .fired)
    }

    @Test func anInterruptAfterCloseDoesNotReachTheNextHolder() {
        var line = DeviceLineState.idle

        let delivered = line.deliver()
        let enabled = line.arm()
        let taken = line.take()

        #expect(!delivered)
        #expect(enabled)
        #expect(!taken)
        #expect(line == .armed)
    }
}
