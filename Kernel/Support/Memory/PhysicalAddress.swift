/// An address on the physical bus. Not a pointer: nothing can be read through it.
///
/// Device registers and the kernel's own image are named by physical addresses; a stretch of
/// memory is a `Range<PhysicalAddress>`.
public struct PhysicalAddress: Equatable, Comparable, Sendable {
    /// The address as a number of bytes from the start of the physical address space.
    public let rawValue: UInt64

    /// Makes an address from its number.
    public init(_ rawValue: UInt64) {
        self.rawValue = rawValue
    }

    /// Orders addresses by their position on the bus, lowest first.
    public static func < (lhs: PhysicalAddress, rhs: PhysicalAddress) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// The address `byteCount` bytes above this one.
    ///
    /// - Important: Traps when the result would lie beyond the end of the 64-bit address space.
    public func advanced(by byteCount: UInt64) -> PhysicalAddress {
        PhysicalAddress(rawValue + byteCount)
    }
}
