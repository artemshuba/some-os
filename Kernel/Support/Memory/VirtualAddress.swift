/// An address as the CPU sees it once translation is on: the tables decide which physical address
/// it reaches. Not a pointer: nothing can be read through it.
///
/// A wrapper like ``PhysicalAddress``, and the two never convert implicitly, so a table cannot be
/// handed a physical address where it expects a virtual one. The kernel maps itself at the same
/// numbers, but the type still says which side of the tables an address is on.
public struct VirtualAddress: Comparable, Hashable, Sendable {
    /// The address as a number of bytes from the start of the virtual address space.
    public let rawValue: UInt64

    /// Makes an address from its number.
    public init(_ rawValue: UInt64) {
        self.rawValue = rawValue
    }

    /// Orders addresses by their position in the address space, lowest first.
    public static func < (lhs: VirtualAddress, rhs: VirtualAddress) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// The address `byteCount` bytes above this one.
    ///
    /// - Important: Traps when the result would lie beyond the end of the 64-bit address space.
    public func advanced(by byteCount: UInt64) -> VirtualAddress {
        VirtualAddress(rawValue + byteCount)
    }
}
