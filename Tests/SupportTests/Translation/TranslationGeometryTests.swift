import Support
import Testing

/// The level arithmetic of ``TranslationGeometry`` and the page arithmetic of ``PageGeometry``.
struct TranslationGeometryTests {
    @Test func eachLevelCoversFiveHundredTwelveTimesTheNext() {
        #expect(TranslationGeometry.blockByteCount(atLevel: 0) == nil, "level 0 holds links only")
        #expect(TranslationGeometry.blockByteCount(atLevel: 1) == 1 << 30, "1 GiB")
        #expect(TranslationGeometry.blockByteCount(atLevel: 2) == 1 << 21, "2 MiB")
        #expect(TranslationGeometry.blockByteCount(atLevel: 3) == 1 << 12, "4 KiB")
    }

    @Test func eachLevelIsIndexedByNineBitsOfTheAddress() {
        let address = VirtualAddress((5 << 39) | (6 << 30) | (7 << 21) | (8 << 12) | 0x123)

        #expect(TranslationGeometry.index(of: address, atLevel: 0) == 5)
        #expect(TranslationGeometry.index(of: address, atLevel: 1) == 6)
        #expect(TranslationGeometry.index(of: address, atLevel: 2) == 7)
        #expect(TranslationGeometry.index(of: address, atLevel: 3) == 8)
    }

    @Test func onlyAddressesBelowTwoToTheFortyEighthAreTranslated() {
        #expect(TranslationGeometry.isTranslated((1 << 48) - 1, byteCount: 1), "the last byte")
        #expect(!TranslationGeometry.isTranslated(1 << 48, byteCount: 1), "the first byte past the end")
        #expect(!TranslationGeometry.isTranslated((1 << 48) - 0x1000, byteCount: 0x2000), "a run across the end")
    }

    @Test func pageArithmeticRoundsToFourKibibytes() {
        #expect(PageGeometry.pageByteCount == 4096)
        #expect(PageGeometry.isPageAligned(0x4020_0000))
        #expect(!PageGeometry.isPageAligned(0x4020_0800))
        #expect(PageGeometry.roundDown(0x4020_0fff) == 0x4020_0000)
        #expect(PageGeometry.roundUp(0x4020_0001) == 0x4020_1000)
        #expect(PageGeometry.roundUp(0x4020_1000) == 0x4020_1000, "an aligned value stays")
    }

    @Test func roundingUpPastTheEndOfTheAddressSpaceIsNil() {
        #expect(PageGeometry.roundUp(UInt64.max) == nil)
    }

    @Test func virtualAddressesOrderAndAdvanceLikePhysicalOnes() {
        let base = VirtualAddress(0x4020_0000)

        #expect(base.advanced(by: 0x1000) == VirtualAddress(0x4020_1000))
        #expect(base < base.advanced(by: 1))
    }
}
