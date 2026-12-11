import _Volatile

/// One 32-bit device register. Loading and storing it are the only things it can do, and the
/// compiler neither drops nor reorders them.
///
/// This is the one fence around memory-mapped I/O: `load()` and `store(_:)` are the only code in the
/// kernel that turns a number into a memory access. Only ``MMIORegion`` makes registers, and only
/// at addresses inside its own range and aligned to 32 bits, which it checks, so the address a
/// register holds always lies in a device's register window and suits a 32-bit access.
///
/// - Context: Any. A load or a store is one 32-bit access with no lock; the driver that owns the
///   region serializes its callers.
public struct Register<Value: RegisterValue> {
    /// The register's address. The MMU is off, so the physical address is the one the CPU uses.
    private let address: UInt

    /// Makes the register at `address`, which ``MMIORegion/register(at:as:)`` has checked to lie
    /// inside its region and to be aligned to the register's size.
    init(address: UInt) {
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
