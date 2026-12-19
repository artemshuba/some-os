import Testing

@testable import Support

/// The thread-stack region's bookkeeping: lowest slot first, slots that keep their stack mapped,
/// and counts that agree with what is handed out.
///
/// Swift Testing's macros cannot take a noncopyable value, even as an argument, so each check reads
/// the region into a local first.
@Suite struct ThreadStackRegionTests {
    /// A small region where the slots cross two words of the bitmap: 130 slots.
    private static let smallRegion =
        VirtualAddress(
            0x40_0000_0000)..<VirtualAddress(
            0x40_0000_0000 + 130 * ThreadStackLayout.slotByteCount)

    @Test func slotsAreHandedOutLowestFirstAndMappedWithNoGap() {
        var region = ThreadStackRegion(layout: ThreadStackLayout(region: Self.smallRegion))

        for expected in 0..<3 {
            let slot = region.lowestFreeSlot()
            let wasMapped = region.isMapped(expected)
            #expect(slot == expected)
            #expect(!wasMapped)
            region.take(expected)
        }

        let mapped = region.mappedSlotCount
        let inUse = region.slotsInUse
        #expect(mapped == 3)
        #expect(inUse == 3)
    }

    @Test func aReturnedSlotIsReusedAndStaysMapped() {
        var region = ThreadStackRegion(layout: ThreadStackLayout(region: Self.smallRegion))
        region.take(0)
        region.take(1)
        region.take(2)
        region.release(1)

        let inUse = region.slotsInUse
        let free = region.lowestFreeSlot()
        let stillMapped = region.isMapped(1)
        #expect(inUse == 2)
        #expect(free == 1)
        #expect(stillMapped)

        region.take(1)

        let mapped = region.mappedSlotCount
        let next = region.lowestFreeSlot()
        #expect(mapped == 3)
        #expect(next == 3)
    }

    @Test func theSearchCrossesAFullWord() {
        var region = ThreadStackRegion(layout: ThreadStackLayout(region: Self.smallRegion))

        for slot in 0..<100 {
            region.take(slot)
        }

        region.release(70)
        let returned = region.lowestFreeSlot()
        #expect(returned == 70)

        region.take(70)
        let next = region.lowestFreeSlot()
        #expect(next == 100)
    }

    @Test func aFullRegionHasNoFreeSlot() {
        var region = ThreadStackRegion(layout: ThreadStackLayout(region: Self.smallRegion))

        while let slot = region.lowestFreeSlot() {
            region.take(slot)
        }

        let inUse = region.slotsInUse
        let mapped = region.mappedSlotCount
        #expect(inUse == 130)
        #expect(mapped == 130)

        region.release(129)
        let free = region.lowestFreeSlot()
        #expect(free == 129)
    }

    @Test func returnedSlotsOnBothSidesOfAWordBoundaryAreReusedLowestFirst() {
        var region = ThreadStackRegion(layout: ThreadStackLayout(region: Self.smallRegion))

        for slot in 0..<130 {
            region.take(slot)
        }

        region.release(64)
        region.release(63)
        let lastInFirstWord = region.lowestFreeSlot()
        #expect(lastInFirstWord == 63)

        region.take(63)
        let firstInSecondWord = region.lowestFreeSlot()
        #expect(firstInSecondWord == 64)

        region.take(64)
        let full = region.lowestFreeSlot()
        #expect(full == nil)
    }
}
