import Support
import Testing

/// The bits of each shape of ``TranslationDescriptor``, pinned to Arm DDI 0487 M.d Table D8-52, and
/// the refusal of entries the kernel never writes.
///
/// `boot.S` writes the same descriptors by hand, so the expected raw values here are the values it
/// must use; the start-state audit compares the two on every boot.
struct TranslationDescriptorTests {
    @Test func aCodePageIsReadOnlyAndExecutableAtEL1Only() {
        let page = TranslationDescriptor.page(PhysicalAddress(0x4020_0000), .code)

        #expect(page.rawValue(level: 3) == 0x0040_0000_4020_0783, "AF, Inner Shareable, AP[2], UXN, page type")
    }

    @Test func aConstantsPageIsReadOnlyAndNeverExecutable() {
        let page = TranslationDescriptor.page(PhysicalAddress(0x4021_0000), .constants)

        #expect(page.rawValue(level: 3) == 0x0060_0000_4021_0783, "the code page's bits plus PXN")
    }

    @Test func aDataPageIsWritableAndNeverExecutable() {
        let page = TranslationDescriptor.page(PhysicalAddress(0x4021_5000), .data)

        #expect(page.rawValue(level: 3) == 0x0060_0000_4021_5703, "AF, Inner Shareable, PXN, UXN, no AP[2]")
    }

    @Test func aDevicePageUsesTheSecondMemoryAttributeAndNoShareabilityBits() {
        let page = TranslationDescriptor.page(PhysicalAddress(0x0900_0000), .device)

        #expect(page.rawValue(level: 3) == 0x0060_0000_0900_0407, "AttrIndx 1, AF, PXN, UXN")
    }

    @Test func aBoxCodePageIsReadOnlyForBothLevelsAndExecutableAtEL0Only() {
        let page = TranslationDescriptor.page(PhysicalAddress(0x4100_0000), .boxCode)

        #expect(page.rawValue(level: 3) == 0x0020_0000_4100_0FC3, "AF, Inner Shareable, AP 0b11, nG, PXN")
    }

    @Test func aBoxConstantsPageIsReadOnlyForBothLevelsAndNeverExecutable() {
        let page = TranslationDescriptor.page(PhysicalAddress(0x4100_1000), .boxConstants)

        #expect(page.rawValue(level: 3) == 0x0060_0000_4100_1FC3, "the box code page's bits plus UXN")
    }

    @Test func aBoxDataPageIsWritableForBothLevelsAndNeverExecutable() {
        let page = TranslationDescriptor.page(PhysicalAddress(0x4100_2000), .boxData)

        #expect(page.rawValue(level: 3) == 0x0060_0000_4100_2F43, "AF, Inner Shareable, AP 0b01, nG, PXN, UXN")
    }

    @Test func aBlockClearsTheTypeBitThatAPageSets() {
        let block = TranslationDescriptor.block(PhysicalAddress(0x4000_0000), .constants)

        #expect(block.rawValue(level: 2) == 0x0060_0000_4000_0781, "a 2 MiB block of constants")
    }

    @Test func aTableLinkHoldsOnlyTheAddressAndTheType() {
        let link = TranslationDescriptor.table(PhysicalAddress(0x4021_6000))

        #expect(link.rawValue(level: 0) == 0x4021_6003, "no table attributes are set")
    }

    @Test func everyShapeDecodesToItself() {
        let cases: [(TranslationDescriptor, Int)] = [
            (.invalid, 0), (.table(PhysicalAddress(0x7000_0000)), 1),
            (.block(PhysicalAddress(0x4000_0000), .data), 1), (.block(PhysicalAddress(0x4020_0000), .device), 2),
            (.page(PhysicalAddress(0x4020_1000), .code), 3), (.page(PhysicalAddress(0x4020_2000), .constants), 3),
            (.page(PhysicalAddress(0x4100_0000), .boxCode), 3), (.page(PhysicalAddress(0x4100_1000), .boxConstants), 3),
            (.page(PhysicalAddress(0x4100_2000), .boxData), 3),
        ]

        for (descriptor, level) in cases {
            let decoded = TranslationDescriptor(rawValue: descriptor.rawValue(level: level), level: level)
            #expect(decoded == descriptor, "\(descriptor) survives encoding at level \(level)")
        }
    }

    @Test func anEntryWithBitZeroClearIsInvalidWhateverElseItHolds() {
        #expect(TranslationDescriptor(rawValue: 0xFFFF_FFFF_FFFF_FFFE, level: 2) == .invalid)
    }

    @Test func aTableLinkWithTableAttributesIsUnrecognized() {
        let raw: UInt64 = 0x4021_6003 | (1 << 63)

        #expect(TranslationDescriptor(rawValue: raw, level: 0) == .unrecognized(raw), "NSTable is never written")
    }

    @Test func aBlockAtLevelZeroIsUnrecognized() {
        let raw: UInt64 = 0x0060_0000_0000_0701

        #expect(TranslationDescriptor(rawValue: raw, level: 0) == .unrecognized(raw), "needs 52-bit addresses")
    }

    @Test func bitOneClearAtLevelThreeIsUnrecognized() {
        let raw: UInt64 = 0x0060_0000_4021_5701

        #expect(TranslationDescriptor(rawValue: raw, level: 3) == .unrecognized(raw), "reserved at level 3")
    }

    @Test func aPageWithoutTheAccessFlagIsUnrecognized() {
        let raw: UInt64 = 0x0060_0000_4021_5703 & ~(1 << 10)

        #expect(TranslationDescriptor(rawValue: raw, level: 3) == .unrecognized(raw), "the kernel always sets AF")
    }

    @Test func aWritableExecutablePageIsUnrecognized() {
        let raw: UInt64 = 0x0040_0000_4021_5703

        #expect(TranslationDescriptor(rawValue: raw, level: 3) == .unrecognized(raw), "no use is both")
    }

    @Test func aBlockWhoseAddressIsNotAlignedToItsSizeIsUnrecognized() {
        let raw: UInt64 = 0x0060_0000_4020_1701

        #expect(TranslationDescriptor(rawValue: raw, level: 2) == .unrecognized(raw), "a 2 MiB block on a 4 KiB line")
    }
}
