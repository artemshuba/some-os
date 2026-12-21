import Testing

@testable import LoaderSupport

/// The node QEMU 11.1.4's firmware gives a virtio-mmio disk, byte by byte, and what differs from it.
struct DevicePathNodeTests {
    /// Type 1, subtype 4, 28 bytes, the transport's GUID and the address 0x0a003c00.
    private static let measured: [UInt8] = [
        0x01, 0x04, 0x1c, 0x00,
        0x9e, 0xca, 0x7d, 0x83, 0x74, 0xe8, 0x82, 0x4d, 0xb2, 0x9a, 0x23, 0xfe, 0x0e, 0x23, 0xd1, 0xe2,
        0x00, 0x3c, 0x00, 0x0a, 0x00, 0x00, 0x00, 0x00,
    ]

    /// `#expect` cannot take a view apart, so the views stay in these.
    private static func address(in bytes: [UInt8]) -> UInt64? {
        DevicePathNode.transportAddress(in: bytes.span.bytes)
    }

    private static func address(in bytes: ArraySlice<UInt8>) -> UInt64? {
        address(in: Array(bytes))
    }

    private static func hasTransportLength(_ bytes: ArraySlice<UInt8>) -> Bool {
        let whole = Array(bytes)
        return DevicePathNode.hasTransportLength(whole.span.bytes)
    }

    @Test
    func theMeasuredNodeNamesItsTransport() {
        #expect(Self.hasTransportLength(Self.measured.prefix(4)))
        #expect(Self.address(in: Self.measured) == 0x0a00_3c00)
    }

    /// Another type, subtype, length or GUID is another device.
    @Test(arguments: 0..<20)
    func aNodeThatDiffersBeforeItsAddressNamesNothing(offset: Int) {
        var bytes = Self.measured
        bytes[offset] ^= 1
        #expect(Self.address(in: bytes) == nil)
    }

    @Test
    func anEmptyAddressOrACutNodeNamesNothing() {
        #expect(Self.address(in: Self.measured.prefix(20) + [UInt8](repeating: 0, count: 8)) == nil)
        #expect(Self.address(in: Self.measured.dropLast()) == nil)
    }

    /// The end of a path is a node of four bytes: nothing after it may be read.
    @Test
    func theEndOfAPathIsNoTransport() {
        let end: [UInt8] = [0x7f, 0xff, 0x04, 0x00]
        #expect(!Self.hasTransportLength(end[...]))
        #expect(!Self.hasTransportLength(end.prefix(3)))
    }
}
