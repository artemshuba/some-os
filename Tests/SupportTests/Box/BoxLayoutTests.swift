import Support
import Testing

/// Which pages of a box's region a mapping may ask for: every refusal comes before any
/// arithmetic that could overflow.
struct BoxLayoutTests {
    private static let page = PageGeometry.pageByteCount

    @Test func pagesInsideTheRegionAreGiven() {
        let start = BoxLayout.programBase

        #expect(BoxLayout.pages(at: start, count: 3) == start..<start.advanced(by: 3 * Self.page))
    }

    @Test func theLastPageOfTheRegionIsGiven() {
        let last = VirtualAddress(BoxLayout.region.upperBound.rawValue - Self.page)

        #expect(BoxLayout.pages(at: last, count: 1) == last..<BoxLayout.region.upperBound)
    }

    @Test func zeroOrANegativeCountIsRefused() {
        #expect(BoxLayout.pages(at: BoxLayout.programBase, count: 0) == nil)
        #expect(BoxLayout.pages(at: BoxLayout.programBase, count: -1) == nil)
        #expect(BoxLayout.pages(at: BoxLayout.programBase, count: Int.min) == nil)
    }

    @Test func aCountPastTheRegionIsRefused() {
        let last = VirtualAddress(BoxLayout.region.upperBound.rawValue - Self.page)

        #expect(BoxLayout.pages(at: last, count: 2) == nil)
        #expect(BoxLayout.pages(at: BoxLayout.programBase, count: Int.max) == nil)
    }

    @Test func anAddressOffAPageIsRefused() {
        #expect(BoxLayout.pages(at: BoxLayout.programBase.advanced(by: 8), count: 1) == nil)
    }

    @Test func addressesOutsideTheRegionAreRefused() {
        #expect(BoxLayout.pages(at: VirtualAddress(BoxLayout.region.lowerBound.rawValue - Self.page), count: 1) == nil)
        #expect(BoxLayout.pages(at: BoxLayout.region.upperBound, count: 1) == nil)
        #expect(BoxLayout.pages(at: VirtualAddress(UInt64.max & ~(Self.page - 1)), count: 1) == nil)
    }
}
