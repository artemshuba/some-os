/// Why bytes are no packet of the protocol they came as. The receiver drops them.
public enum PacketError: Error, Equatable, Sendable {
    /// The bytes end before the packet does.
    case truncated

    /// The packet is of a version, or for a kind of address, that this library does not read.
    case unsupportedFormat

    /// A length in the packet contradicts another, or is less than its header takes.
    case invalidLength

    /// The checksum does not match the bytes.
    case badChecksum

    /// The sender's hardware address names no single station.
    case invalidHardwareAddress
}
