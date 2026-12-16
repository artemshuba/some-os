import Support
import _Volatile

/// One 32-bit device register. Loading and storing it are the only things it can do, and the
/// compiler neither drops nor reorders them.
///
/// This file also provides byte access for packed device configuration fields.
/// `DeviceRegisters` in someOS handles register accesses for driver domains. Only
/// ``MMIORegion`` makes a word register, after checking the address and its alignment.
///
/// - Context: Any. A load or a store is one 32-bit access with no lock; the driver that owns the
///   region serializes its callers.
public struct Register<Value: RegisterValue> {
    /// The register's address. Device registers are mapped at their own addresses, so the physical
    /// address is the one the CPU uses.
    private let address: UInt

    /// Makes the register at `address`, which ``MMIORegion/register(at:as:)`` has checked to lie
    /// inside its region and to be aligned to the register's size.
    fileprivate init(address: UInt) {
        self.address = address
    }

    /// Reads the register once.
    public func load() -> Value {
        // Valid because the address lies inside a device's register window (see `init`), which the
        // MMU-less machine maps to the device itself, and is aligned for a 32-bit access.
        let rawValue = unsafe VolatileMappedRegister<UInt32>(unsafeBitPattern: address).load()
        return Value(rawValue: rawValue)
    }

    /// Writes the register once.
    public func store(_ value: Value) {
        // Valid for the same reason as `load()`: an aligned address inside a register window.
        unsafe VolatileMappedRegister<UInt32>(unsafeBitPattern: address).store(value.rawValue)
    }
}

// Keep the checked factory in the only file that can construct a register from an address.
extension MMIORegion {
    /// Reads one packed configuration field. Any byte address is aligned for UInt8.
    borrowing func loadByte(at offset: UInt64) -> UInt8 {
        precondition(offset < byteCount, "a byte must lie inside its region")
        let address = addresses.lowerBound.advanced(by: offset)
        // Valid because the checked byte lies inside the mapped device window.
        return unsafe VolatileMappedRegister<UInt8>(unsafeBitPattern: UInt(address.rawValue)).load()
    }

    /// Writes only the selected byte, preserving adjacent read-only fields.
    borrowing func storeByte(_ value: UInt8, at offset: UInt64) {
        precondition(offset < byteCount, "a byte must lie inside its region")
        let address = addresses.lowerBound.advanced(by: offset)
        // Valid for the same reason as loadByte(at:).
        unsafe VolatileMappedRegister<UInt8>(unsafeBitPattern: UInt(address.rawValue)).store(value)
    }

    /// The size of a word register in bytes, and the alignment each one needs.
    private static let registerByteCount = UInt64(MemoryLayout<UInt32>.size)

    /// The register `byteOffset` bytes into the region.
    ///
    /// - Important: Traps when the register lies outside the region or its address is not aligned
    ///   to its size. A driver checks the region's size once, when it takes the region, and then
    ///   asks only for its own fixed offsets.
    public borrowing func register<Value: RegisterValue>(
        at byteOffset: UInt64,
        as type: Value.Type = Value.self
    ) -> Register<Value> {
        precondition(
            byteOffset < byteCount && byteCount - byteOffset >= Self.registerByteCount,
            "a register must lie inside its region"
        )

        // The access must be aligned, not only the offset: a 32-bit access to Device memory at an
        // unaligned address faults, and registers are mapped as Device memory.
        let address = addresses.lowerBound.advanced(by: byteOffset)
        precondition(address.rawValue % Self.registerByteCount == 0, "a register must be aligned to its size")

        return Register(address: UInt(address.rawValue))
    }
}
