/// A 48-bit Ethernet address.
public struct HardwareAddress: Equatable, Sendable, BitwiseCopyable {
    /// The bytes of an address.
    public static let byteCount = 6

    /// The bit of ``rawValue`` that marks a group of stations: the lowest of the first byte
    /// (RFC 9542, 2.1, the bit M).
    private static let groupBit: UInt64 = 0x0100_0000_0000

    /// The address every station receives: all ones.
    public static var broadcast: HardwareAddress {
        HardwareAddress(0xff, 0xff, 0xff, 0xff, 0xff, 0xff)
    }

    /// The address with every bit clear, which stands for an unknown one in an ARP request.
    static var unknown: HardwareAddress {
        HardwareAddress(0, 0, 0, 0, 0, 0)
    }

    /// The address as a number, its first byte the most significant of the lower 48 bits.
    public let rawValue: UInt64

    /// Whether the address is many stations': a multicast or the broadcast address.
    public var isGroup: Bool {
        rawValue & Self.groupBit != 0
    }

    /// Whether the address can be one station's own: neither a group's nor all zeros.
    public var isStation: Bool {
        rawValue != 0 && !isGroup
    }

    /// The address with this number, or nil when it takes more than 48 bits.
    public init?(rawValue: UInt64) {
        guard rawValue >> (Self.byteCount * UInt8.bitWidth) == 0 else {
            return nil
        }

        self.rawValue = rawValue
    }

    /// The address of these bytes, in the order they have on the wire.
    public init(_ first: UInt8, _ second: UInt8, _ third: UInt8, _ fourth: UInt8, _ fifth: UInt8, _ sixth: UInt8) {
        let high = UInt64(first) << 40 | UInt64(second) << 32 | UInt64(third) << 24
        let low = UInt64(fourth) << 16 | UInt64(fifth) << 8 | UInt64(sixth)
        rawValue = high | low
    }

    /// The address that starts at `offset` in `bytes`.
    ///
    /// - Precondition: ``byteCount`` bytes lie there.
    public init(in bytes: Span<UInt8>, at offset: Int = 0) {
        self.init(
            bytes[offset], bytes[offset + 1], bytes[offset + 2],
            bytes[offset + 3], bytes[offset + 4], bytes[offset + 5])
    }

    /// Stores the address at `offset`, in the order its bytes have on the wire.
    ///
    /// - Precondition: ``byteCount`` bytes fit there.
    public func store(into bytes: inout MutableSpan<UInt8>, at offset: Int = 0) {
        for index in 0..<Self.byteCount {
            let shift = (Self.byteCount - 1 - index) * UInt8.bitWidth
            bytes[offset + index] = UInt8(truncatingIfNeeded: rawValue >> shift)
        }
    }
}
