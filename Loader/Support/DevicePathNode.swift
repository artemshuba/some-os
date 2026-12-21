/// The first node of a UEFI device path, as far as the loader reads it: the transport a virtio-mmio device
/// sits behind.
///
/// EDK II describes such a transport with a vendor-defined hardware node (UEFI 2.11 §10.3.2.3) of its own
/// GUID, whose data is the physical address of the transport's registers. Measured with the firmware of
/// QEMU 11.1.4, which names a virtio-mmio disk's partition with three nodes: this one, the partition and the end.
enum DevicePathNode {
    /// The bytes every node starts with: its type, its subtype and its length (UEFI 2.11 §10.2).
    static let headerByteCount = 4

    /// The bytes of the whole node: the header, the GUID and one address.
    static let transportByteCount = 28

    /// Hardware Device Path and its Vendor subtype, in the order the node holds them.
    private static let vendorHardware: UInt16 = 0x0401

    /// Where the node's length, its GUID's two halves and its address start.
    private static let lengthOffset = 2
    private static let identifierOffset = 4
    private static let addressOffset = 20

    /// 837DCA9E-E874-4D82-B29A-23FE0E23D1E2 as two little-endian words.
    private static let transportIdentifier: (UInt64, UInt64) = (0x4d82_e874_837d_ca9e, 0xe2d1_230e_fe23_9ab2)

    /// Whether the node that starts with `header` is as long as a transport's, so that the rest may be read.
    static func hasTransportLength(_ header: RawSpan) -> Bool {
        header.byteCount >= headerByteCount
            && header.littleEndian(fromByteOffset: lengthOffset, as: UInt16.self) == transportByteCount
    }

    /// The address of the virtio-mmio transport `node` describes; nil when it describes anything else.
    static func transportAddress(in node: RawSpan) -> UInt64? {
        guard node.byteCount == transportByteCount, hasTransportLength(node),
            node.littleEndian(as: UInt16.self) == vendorHardware,
            node.littleEndian(fromByteOffset: identifierOffset, as: UInt64.self) == transportIdentifier.0,
            node.littleEndian(fromByteOffset: identifierOffset + 8, as: UInt64.self) == transportIdentifier.1
        else { return nil }

        let address = node.littleEndian(fromByteOffset: addressOffset, as: UInt64.self)
        return address == 0 ? nil : address
    }
}
