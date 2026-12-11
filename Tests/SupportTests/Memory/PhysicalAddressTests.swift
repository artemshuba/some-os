import Support
import Testing

struct PhysicalAddressTests {
    @Test func addressesAreOrderedByTheirNumber() {
        let lower = PhysicalAddress(0x0900_0000)
        let higher = PhysicalAddress(0x4000_0000)

        let lowerComesFirst = lower < higher
        let higherComesFirst = higher < lower

        #expect(lowerComesFirst, "the device window lies below the start of RAM")
        #expect(!higherComesFirst, "ordering is not symmetric")
    }

    @Test func addressesWithTheSameNumberAreEqual() {
        let first = PhysicalAddress(0x4020_0000)
        let second = PhysicalAddress(0x4020_0000)

        let areEqual = first == second

        #expect(areEqual, "an address is identified by its number alone")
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

        let containsStart = window.contains(start)
        let containsLastByte = window.contains(start.advanced(by: 0xFFF))
        let containsEnd = window.contains(start.advanced(by: 0x1000))
        let containsBelow = window.contains(PhysicalAddress(0x08FF_FFFF))

        #expect(containsStart, "the first byte of the window is inside it")
        #expect(containsLastByte, "the last byte of a 4 KiB window is inside it")
        #expect(!containsEnd, "the end of a half-open range is outside it")
        #expect(!containsBelow, "the byte before the window is outside it")
    }
}
