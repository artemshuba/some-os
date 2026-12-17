/// Untagged Ethernet II, without the FCS. Addresses and EtherType are in wire order.
public enum EthernetFrame {
    public static let headerBytes = 14
    public static let maximumBytes = 1514

    public static func fits(offset: Int, length: Int, capacity: Int) -> Bool {
        offset >= 0 && length >= headerBytes && length <= maximumBytes && capacity >= length
            && offset <= capacity - length
    }

    /// The two addresses followed by the network-order protocol number.
    public static func header(_ bytes: Span<UInt8>) -> (destination: UInt64, source: UInt64, type: UInt16)? {
        guard bytes.count >= headerBytes else { return nil }
        var destination: UInt64 = 0
        var source: UInt64 = 0

        for index in 0..<6 {
            destination = (destination << 8) | UInt64(bytes[index])
            source = (source << 8) | UInt64(bytes[6 + index])
        }

        return (destination, source, UInt16(bytes[12]) << 8 | UInt16(bytes[13]))
    }

    public static func writeHeader(
        to bytes: inout MutableSpan<UInt8>, destination: UInt64, source: UInt64, type: UInt16
    ) {
        precondition(bytes.count >= headerBytes)

        for index in 0..<6 {
            let shift = (5 - index) * 8
            bytes[index] = UInt8(truncatingIfNeeded: destination >> shift)
            bytes[6 + index] = UInt8(truncatingIfNeeded: source >> shift)
        }

        bytes[12] = UInt8(type >> 8)
        bytes[13] = UInt8(truncatingIfNeeded: type)
    }
}
