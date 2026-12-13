import Support
import Testing

/// How a box's budget of page frames hands out frames, and refuses past its end.
struct BoxFrameBudgetTests {
    /// A budget of four pages from 0x4100_0000.
    private static let frames = PhysicalAddress(0x4100_0000)..<PhysicalAddress(0x4100_4000)

    @Test func framesComeInOrderFromTheStart() {
        var budget = BoxFrameBudget(frames: Self.frames)

        #expect(budget.take(pageCount: 2) == PhysicalAddress(0x4100_0000)..<PhysicalAddress(0x4100_2000))
        #expect(budget.takeTableFrame() == PhysicalAddress(0x4100_2000))
        #expect(budget.remainingPageCount == 1)
    }

    @Test func askingForMoreThanIsLeftTakesNothing() {
        var budget = BoxFrameBudget(frames: Self.frames)
        _ = budget.take(pageCount: 3)

        #expect(budget.take(pageCount: 2) == nil)
        #expect(budget.remainingPageCount == 1, "the refused request took nothing")
        #expect(budget.takeTableFrame() == PhysicalAddress(0x4100_3000))
        #expect(budget.takeTableFrame() == nil)
    }
}
