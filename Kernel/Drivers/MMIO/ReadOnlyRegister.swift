/// A device register that software only reads. It has no `store`, so writing it does not compile.
///
/// For a register whose read is the whole point and whose write means nothing, or worse: reading
/// the GIC's `GICC_IAR` acknowledges an interrupt, and the register is read-only (Arm IHI 0048B.b,
/// Table 4-2). A driver states the direction once, where it takes the register from its region,
/// and the compiler holds every later use to it.
///
/// It wraps a ``Register``, made by its region with the region's checks, so it reaches the same
/// address with the same single 32-bit access.
///
/// - Context: Any. A load is one 32-bit access with no lock; the driver that owns the region
///   serializes its callers.
public struct ReadOnlyRegister<Value: RegisterValue> {
    /// The register, checked by its region to lie inside it and to be aligned.
    private let register: Register<Value>

    /// Makes the read-only view of `register`. Only ``MMIORegion/readOnlyRegister(at:as:)`` calls
    /// it, so a read-only register always comes from a region.
    fileprivate init(_ register: Register<Value>) {
        self.register = register
    }

    /// Reads the register once.
    public func load() -> Value {
        register.load()
    }
}

// Keep the factory beside the only initializer it can call.
extension MMIORegion {
    /// The register `byteOffset` bytes into the region, which software only reads.
    ///
    /// - Important: Traps when the register lies outside the region or its address is not aligned
    ///   to its size, as ``register(at:as:)`` does.
    public borrowing func readOnlyRegister<Value: RegisterValue>(
        at byteOffset: UInt64,
        as type: Value.Type = Value.self
    ) -> ReadOnlyRegister<Value> {
        ReadOnlyRegister(register(at: byteOffset, as: type))
    }
}
