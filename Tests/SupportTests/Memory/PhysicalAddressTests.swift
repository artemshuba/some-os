import Support
import Testing

/// Ordering, equality and arithmetic of ``PhysicalAddress``, and ranges of addresses.
struct PhysicalAddressTests {
    @Test func addressesAreOrderedByTheirNumber() {
        let lower = PhysicalAddress(0x0900_0000)
        let higher = PhysicalAddress(0x4000_0000)

        #expect(lower < higher, "the device window lies below the start of RAM")
        #expect(!(higher < lower), "ordering is not symmetric")
    }

    @Test func addressesWithTheSameNumberAreEqual() {
        let first = PhysicalAddress(0x4020_0000)
        let second = PhysicalAddress(0x4020_0000)

        #expect(first == second, "an address is identified by its number alone")
    }

    @Test func advancingMovesTheAddressUpByTheByteCount() {
        let ramStart = PhysicalAddress(0x4000_0000)

        let kernelBase = ramStart.advanced(by: 0x20_0000)

        #expect(kernelBase.rawValue == 0x4020_0000, "two MiB above the start of RAM")
    }

    @Test func advancingByZeroKeepsTheAddress() {
        let address = PhysicalAddress(0x0900_0000)

        let advanced = address.advanced(by: 0)

        #expect(advanced == address, "a zero byte count is no movement")
    }

    @Test func aRangeContainsItsLowerBoundButNotItsUpperBound() {
        let start = PhysicalAddress(0x0900_0000)
        let window = start..<start.advanced(by: 0x1000)

        #expect(window.contains(start), "the first byte of the window is inside it")
        #expect(window.contains(start.advanced(by: 0xFFF)), "the last byte of a 4 KiB window is inside it")
        #expect(!window.contains(start.advanced(by: 0x1000)), "the end of a half-open range is outside it")
        #expect(!window.contains(PhysicalAddress(0x08FF_FFFF)), "the byte before the window is outside it")
    }
}
