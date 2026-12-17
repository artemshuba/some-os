import IPv4
import Testing

struct HardwareAddressTests {
    @Test func anAddressIsTheSameFromItsBytesAndItsNumber() throws {
        let address = HardwareAddress(0x52, 0x54, 0x00, 0x12, 0x34, 0x56)
        var bytes = [UInt8](repeating: 0xee, count: 8)
        var span = bytes.mutableSpan
        address.store(into: &span, at: 1)

        #expect(address.rawValue == 0x5254_0012_3456)
        #expect(HardwareAddress(rawValue: 0x5254_0012_3456) == address)
        #expect(bytes == [0xee, 0x52, 0x54, 0x00, 0x12, 0x34, 0x56, 0xee])
        #expect(HardwareAddress(in: bytes.span, at: 1) == address)
        #expect(HardwareAddress(rawValue: 1 << 48) == nil, "more than six bytes")
    }

    @Test(arguments: [
        (0x0200_0000_0007, false, true), (0x0100_5e00_0001, true, false), (0xffff_ffff_ffff, true, false),
        (0x0000_0000_0000, false, false),
    ])
    func aStationIsNeitherAGroupNorNothing(number: UInt64, isGroup: Bool, isStation: Bool) throws {
        let address = try #require(HardwareAddress(rawValue: number))

        #expect(address.isGroup == isGroup)
        #expect(address.isStation == isStation)
    }
}
