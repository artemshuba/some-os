import Support
import Testing

/// How the kernel finds the frames behind a box's addresses, and refuses what the box may not hand
/// over.
struct BoxMappingsTests {
    /// The box's code page and two data pages, whose frames are not consecutive.
    private static var mappings: BoxMappings {
        var mappings = BoxMappings()
        let base = BoxLayout.programBase

        mappings.record(PhysicalAddress(0x4100_0000)..<PhysicalAddress(0x4100_1000), at: base, for: .boxCode)
        mappings.record(
            PhysicalAddress(0x4200_0000)..<PhysicalAddress(0x4200_1000), at: base.advanced(by: 0x1000), for: .boxData)
        mappings.record(
            PhysicalAddress(0x4300_0000)..<PhysicalAddress(0x4300_1000), at: base.advanced(by: 0x2000), for: .boxData)
        return mappings
    }

    @Test func aRangeInOnePageIsBackedByOneStretch() {
        let start = BoxLayout.programBase.advanced(by: 0x10)

        #expect(
            Self.mappings.backing(of: start..<start.advanced(by: 5), for: .read)
                == [PhysicalAddress(0x4100_0010)..<PhysicalAddress(0x4100_0015)])
    }

    @Test func aRangeAcrossStretchesFollowsEachStretchsFrames() {
        let start = BoxLayout.programBase.advanced(by: 0x1FF0)

        #expect(
            Self.mappings.backing(of: start..<start.advanced(by: 0x20), for: .write)
                == [
                    PhysicalAddress(0x4200_0FF0)..<PhysicalAddress(0x4200_1000),
                    PhysicalAddress(0x4300_0000)..<PhysicalAddress(0x4300_0010),
                ])
    }

    @Test func aRangeThatLeavesTheMappingsIsRefused() {
        let start = BoxLayout.programBase.advanced(by: 0x2FF0)

        #expect(Self.mappings.backing(of: start..<start.advanced(by: 0x20), for: .read) == nil)
    }

    @Test func kernelAddressesAreNeverTheBoxs() {
        let kernel = VirtualAddress(0x4020_0000)

        #expect(Self.mappings.backing(of: kernel..<kernel.advanced(by: 1), for: .read) == nil)
    }

    @Test func theKernelWritesOnlyBoxData() {
        let code = BoxLayout.programBase

        #expect(Self.mappings.backing(of: code..<code.advanced(by: 1), for: .write) == nil)
    }

    @Test func anEmptyRangeIsBackedByNothing() {
        let anywhere = VirtualAddress(0)

        #expect(Self.mappings.backing(of: anywhere..<anywhere, for: .write) == [])
    }
}
