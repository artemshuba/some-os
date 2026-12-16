import Support
import Testing

struct DeviceLineStateTests {
    private static let holder = SlotHolder.domain(1)
    private static let otherHolder = SlotHolder.domain(2)

    /// A waiter that wakes as its `id`.
    private static func waiter(_ id: Int, heldBy holder: SlotHolder = holder) -> ChannelWaiter<Int> {
        ChannelWaiter(id: UInt64(id), holder: holder, waiter: id)
    }

    /// A line asked for an interrupt.
    private static func armedLine() -> DeviceLineState<Int> {
        var line = DeviceLineState<Int>()
        _ = line.arm()
        return line
    }

    @Test func randomUseLosesNoInterruptAndStrandsNoTask() {
        let failure = RandomSteps<DeviceLineModel>.firstFailure(ofSeeds: 1...500, stepCount: 200)

        #expect(failure == nil, "\(failure.map { "\($0)" } ?? "")")
    }

    @Test func aRetryBeforeDeliveryDoesNotEnableTheLineTwice() {
        var line = DeviceLineState<Int>()
        let first = line.arm()
        let retry = line.arm()

        #expect(first)
        #expect(!retry)
    }

    @Test func aRetryAfterDeliveryTakesTheInterruptWithoutEnablingTheLine() {
        var line = Self.armedLine()
        _ = line.deliver()

        let retry = line.arm()
        let taken = line.take()
        let takenAgain = line.take()

        #expect(!retry)
        #expect(taken)
        #expect(!takenAgain)
        #expect(line.isAtRest)
    }

    @Test func anEarlyPollLeavesTheLineArmedAndADuplicateDeliveryLeavesItFired() {
        var line = Self.armedLine()
        let early = line.take()
        _ = line.deliver()
        _ = line.deliver()
        let taken = line.take()
        let takenAgain = line.take()

        #expect(!early)
        #expect(taken)
        #expect(!takenAgain)
    }

    @Test func anInterruptAfterCloseDoesNotReachTheNextHolder() {
        var line = Self.armedLine()
        _ = line.close()
        _ = line.deliver()
        let enabled = line.arm()
        let taken = line.take()

        #expect(enabled)
        #expect(!taken)
    }

    @Test func oneInterruptWakesEveryTaskThatWaits() {
        var line = Self.armedLine()
        _ = line.wait(Self.waiter(1))
        _ = line.wait(Self.waiter(2))

        let waking = line.deliver()

        #expect(waking == [1, 2])
    }

    @Test func aTaskThatWaitsAfterTheInterruptCameIsHandedBack() {
        var line = Self.armedLine()
        _ = line.deliver()
        let handedBack = line.wait(Self.waiter(1))
        let taken = line.take()

        #expect(handedBack == 1)
        #expect(taken)
    }

    @Test func aTaskThatWaitsOnALineNobodyArmedIsHandedBack() {
        var line = DeviceLineState<Int>()
        let handedBack = line.wait(Self.waiter(1))

        #expect(handedBack == 1)
        #expect(line.isAtRest)
    }

    @Test func aHoldersEndForgetsItsTasksAlone() {
        var line = Self.armedLine()
        _ = line.wait(Self.waiter(1))
        _ = line.wait(Self.waiter(2, heldBy: Self.otherHolder))
        line.reset(droppingWaitersOf: Self.holder)
        let left = line.close()

        #expect(left == [2])
    }
}
