/// A device register that software only writes, or whose written bits each mean "do this". It has
/// no `load`, so the read-modify-write that would be wrong for it does not compile.
///
/// For two kinds of register. One is write-only: writing the GIC's `GICC_EOIR` ends an interrupt
/// (Arm IHI 0048B.b, Table 4-2). The other reads back state, but a write acts only on the bits set
/// in it: a 1 written to a bit of `GICD_ISENABLERn` enables that interrupt and a 0 does nothing
/// (Arm IHI 0048B.b, 4.3.5). The right write is the one bit alone; "load, set a bit, store" is a
/// habit that, used on the twin clear-enable register, disables every interrupt that was on.
///
/// It wraps a ``Register``, made by its region with the region's checks, so it reaches the same
/// address with the same single 32-bit access.
///
/// - Context: Any. A store is one 32-bit access with no lock; the driver that owns the region
///   serializes its callers.
public struct WriteOnlyRegister<Value: RegisterValue> {
    /// The register, checked by its region to lie inside it and to be aligned.
    private let register: Register<Value>

    /// Makes the write-only view of `register`. Only ``MMIORegion/writeOnlyRegister(at:as:)``
    /// calls it, so a write-only register always comes from a region.
    fileprivate init(_ register: Register<Value>) {
        self.register = register
    }

    /// Writes the register once.
    public func store(_ value: Value) {
        register.store(value)
    }
}

// Keep the factory beside the only initializer it can call.
extension MMIORegion {
    /// The register `byteOffset` bytes into the region, which software only writes.
    ///
    /// - Important: Traps when the register lies outside the region or its address is not aligned
    ///   to its size, as ``register(at:as:)`` does.
    public borrowing func writeOnlyRegister<Value: RegisterValue>(
        at byteOffset: UInt64,
        as type: Value.Type = Value.self
    ) -> WriteOnlyRegister<Value> {
        WriteOnlyRegister(register(at: byteOffset, as: type))
    }
}
