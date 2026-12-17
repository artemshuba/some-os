/// An ARP packet that asks for, or gives, the Ethernet address of an IPv4 one (RFC 826, "Packet
/// format").
struct ARPPacket: Equatable {
    /// What the packet does: the field `ar$op`.
    enum Operation: UInt16 {
        case request = 1
        case reply = 2
    }

    /// The bytes of a packet. What follows them in a frame is padding.
    static let byteCount = 28

    /// `ar$hrd`: Ethernet.
    private static let ethernet: UInt16 = 1

    /// Where the fields lie after `ar$hrd`, in bytes: the kind of protocol address, the lengths of
    /// a hardware and of a protocol address, the operation and the four addresses.
    private static let protocolOffset = 2
    private static let hardwareLengthOffset = 4
    private static let protocolLengthOffset = 5
    private static let operationOffset = 6
    private static let senderHardwareOffset = 8
    private static let senderAddressOffset = 14
    private static let targetHardwareOffset = 18
    private static let targetAddressOffset = 24

    /// The bytes of an IPv4 address.
    private static let protocolByteCount: UInt8 = 4

    let operation: Operation

    /// Who sent the packet. The address is zero in a probe for an address not in use yet
    /// (RFC 5227, 2.1.1).
    let senderHardware: HardwareAddress
    let senderAddress: IPv4Address

    /// Whom it is for. A request's hardware address means nothing.
    let targetHardware: HardwareAddress
    let targetAddress: IPv4Address

    /// A packet of these parts.
    init(
        _ operation: Operation, from senderHardware: HardwareAddress, _ senderAddress: IPv4Address,
        to targetHardware: HardwareAddress, _ targetAddress: IPv4Address
    ) {
        self.operation = operation
        self.senderHardware = senderHardware
        self.senderAddress = senderAddress
        self.targetHardware = targetHardware
        self.targetAddress = targetAddress
    }

    /// The packet `bytes` start with.
    ///
    /// - Throws: ``PacketError/truncated``, ``PacketError/unsupportedFormat`` or
    ///   ``PacketError/invalidHardwareAddress``.
    init(in bytes: Span<UInt8>) throws(PacketError) {
        guard bytes.count >= Self.byteCount else {
            throw .truncated
        }

        guard bytes.networkOrder(at: 0, as: UInt16.self) == Self.ethernet,
            bytes.networkOrder(at: Self.protocolOffset, as: UInt16.self) == LinkProtocol.ipv4.rawValue,
            Int(bytes[Self.hardwareLengthOffset]) == HardwareAddress.byteCount,
            bytes[Self.protocolLengthOffset] == Self.protocolByteCount,
            let operation = Operation(rawValue: bytes.networkOrder(at: Self.operationOffset))
        else {
            throw .unsupportedFormat
        }

        self.operation = operation
        senderHardware = HardwareAddress(in: bytes, at: Self.senderHardwareOffset)
        senderAddress = IPv4Address(rawValue: bytes.networkOrder(at: Self.senderAddressOffset))
        targetHardware = HardwareAddress(in: bytes, at: Self.targetHardwareOffset)
        targetAddress = IPv4Address(rawValue: bytes.networkOrder(at: Self.targetAddressOffset))

        guard senderHardware.isStation else {
            throw .invalidHardwareAddress
        }
    }

    /// Stores the packet at the start of `bytes`.
    ///
    /// - Precondition: ``byteCount`` bytes fit there.
    func store(into bytes: inout MutableSpan<UInt8>) {
        bytes.storeNetworkOrder(Self.ethernet, at: 0)
        bytes.storeNetworkOrder(LinkProtocol.ipv4.rawValue, at: Self.protocolOffset)
        bytes[Self.hardwareLengthOffset] = UInt8(HardwareAddress.byteCount)
        bytes[Self.protocolLengthOffset] = Self.protocolByteCount
        bytes.storeNetworkOrder(operation.rawValue, at: Self.operationOffset)
        senderHardware.store(into: &bytes, at: Self.senderHardwareOffset)
        bytes.storeNetworkOrder(senderAddress.rawValue, at: Self.senderAddressOffset)
        targetHardware.store(into: &bytes, at: Self.targetHardwareOffset)
        bytes.storeNetworkOrder(targetAddress.rawValue, at: Self.targetAddressOffset)
    }
}
