/// A packet the library left at the start of the caller's buffer, to be sent in one Ethernet frame.
public struct Transmission: Equatable, Sendable, BitwiseCopyable {
    /// The frame's destination.
    public let destination: HardwareAddress

    /// What the frame carries.
    public let linkProtocol: LinkProtocol

    /// The bytes of the packet. A frame's shortest length is the link's to keep: the packet has no
    /// padding.
    public let byteCount: Int
}
