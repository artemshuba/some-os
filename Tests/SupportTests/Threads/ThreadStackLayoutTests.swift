import Testing

@testable import Support

/// The thread-stack region's arithmetic: where each slot's guard and stack lie, and which slot's
/// guard an address falls in.
@Suite struct ThreadStackLayoutTests {
    /// The region the kernel uses: the last gigabyte of the first 512 GiB.
    private static let kernelRegion = VirtualAddress(511 << 30)..<VirtualAddress(512 << 30)

    /// A slot's size, guard and stack.
    private static let slot = ThreadStackLayout.slotByteCount

    /// A slot's guard.
    private static let guardBytes = ThreadStackLayout.guardByteCount

    @Test func theKernelsRegionHoldsThirtyTwoThousandSlots() {
        let layout = ThreadStackLayout(region: Self.kernelRegion)
        #expect(layout.slotCount == 32768)
        #expect(layout.slotCount == ThreadStackRegion.maximumSlotCount)
        #expect(ThreadStackLayout.stackPageCount == 4)
    }

    @Test func eachSlotIsAGuardBelowAStack() {
        let layout = ThreadStackLayout(region: Self.kernelRegion)
        let base = Self.kernelRegion.lowerBound

        #expect(layout.guardPages(ofSlot: 0) == base..<base.advanced(by: Self.guardBytes))
        #expect(layout.stack(ofSlot: 0) == base.advanced(by: Self.guardBytes)..<base.advanced(by: Self.slot))

        let third = base.advanced(by: 2 * Self.slot)
        #expect(layout.guardPages(ofSlot: 2) == third..<third.advanced(by: Self.guardBytes))
        #expect(layout.stack(ofSlot: 2).upperBound == base.advanced(by: 3 * Self.slot))

        let last = layout.stack(ofSlot: layout.slotCount - 1)
        #expect(last.upperBound == Self.kernelRegion.upperBound)
    }

    @Test func anAddressInAGuardNamesItsSlot() {
        let layout = ThreadStackLayout(region: Self.kernelRegion)
        let base = Self.kernelRegion.lowerBound

        #expect(layout.slot(guarding: base) == 0)
        #expect(layout.slot(guarding: base.advanced(by: Self.guardBytes - 1)) == 0)
        #expect(layout.slot(guarding: base.advanced(by: Self.slot + 0x1ff0)) == 1)
        #expect(layout.slot(guarding: layout.guardPages(ofSlot: layout.slotCount - 1).lowerBound) == 32767)
    }

    @Test func anAddressInAStackOrOutsideTheRegionNamesNoSlot() {
        let layout = ThreadStackLayout(region: Self.kernelRegion)
        let base = Self.kernelRegion.lowerBound

        #expect(layout.slot(guarding: base.advanced(by: Self.guardBytes)) == nil)
        #expect(layout.slot(guarding: base.advanced(by: Self.slot - 1)) == nil)
        #expect(layout.slot(guarding: VirtualAddress(base.rawValue - 1)) == nil)
        #expect(layout.slot(guarding: Self.kernelRegion.upperBound) == nil)
        #expect(layout.slot(guarding: VirtualAddress(0)) == nil)
    }
}
