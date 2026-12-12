import Support

/// The memory the platform's loader leaves the device tree blob in, readable a byte at a time.
///
/// The window is the whole stretch the linker script reserves below the kernel image,
/// ``MemoryMap/deviceTree``; the blob's own header says how much of it the blob fills, and
/// `DeviceTree` checks that header before it trusts anything else. Made only by
/// ``Machine/deviceTreeBlob()``.
///
/// Each read is one byte, loaded through a raw pointer after its offset was checked against the
/// window. A one-byte load cannot be misaligned, which matters while the MMU is off and every data
/// access is to Device memory.
///
/// - Context: Any, while the MMU is off. Reading a byte allocates nothing and takes no lock.
public struct DeviceTreeBlob: ByteSource {
    /// The window's first byte as a number. The MMU is off, so the physical address is the one the
    /// CPU uses.
    private let start: UInt

    /// The size of the window in bytes.
    public let byteCount: Int

    /// Makes the blob over the window the linker script reserves.
    init() {
        let window = MemoryMap.deviceTree
        start = UInt(window.lowerBound.rawValue)
        byteCount = Int(window.upperBound.rawValue - window.lowerBound.rawValue)
    }

    /// The byte `offset` bytes from the start of the window.
    ///
    /// - Important: Traps when `offset` is outside `0..<byteCount`, as ``ByteSource`` requires.
    public func byte(at offset: Int) -> UInt8 {
        precondition(offset >= 0 && offset < byteCount, "a read must lie inside the device tree's window")

        // Valid because the address lies inside the window, which is RAM the linker script keeps
        // free of the kernel image and which the machine maps at that address while the MMU is
        // off, and because a one-byte load cannot be misaligned.
        guard let pointer = unsafe UnsafeRawPointer(bitPattern: start + UInt(offset)) else {
            preconditionFailure("the device tree's window must not start at address zero")
        }

        return unsafe pointer.load(as: UInt8.self)
    }
}
