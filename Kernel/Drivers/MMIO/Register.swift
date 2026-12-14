import Support
import _Volatile

/// One 32-bit device register. Loading and storing it are the only things it can do, and the
/// compiler neither drops nor reorders them.
///
/// This is the drivers' fence around memory-mapped I/O: `load()` and `store(_:)` are the only code in
/// the drivers that turns a number into a memory access; `DeviceRegisters`, in SwiftOS, is the
/// other, for a driver domain. Only ``MMIORegion`` makes registers, and only at addresses inside its
/// own range and aligned to 32 bits, which it checks, so the address a register holds always lies
/// in a device's register window and suits a 32-bit access.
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
    /// The size of every register in bytes, and the alignment each one needs.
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
