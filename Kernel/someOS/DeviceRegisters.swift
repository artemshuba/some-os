import _Volatile

/// The right to one device's registers: 32-bit loads and stores at offsets into its register window,
/// made directly, with no kernel entry.
///
/// A capability: only the kernel makes one, over a window it claimed from the device tree at boot,
/// and it cannot be copied; it may be sent, which moves it. Dropping it closes it, and the window
/// goes back to the kernel. A domain cannot write a register access itself, since that needs
/// `unsafe`; this type makes it, after checking the offset, so a typed domain reaches exactly the
/// registers it was given.
///
/// With ``Register`` in the kernel's drivers, this is one of the two places that turn a number into a
/// memory access, and like it, it accepts only an address it has checked lies in a device's window.
public struct DeviceRegisters: ~Copyable, Transferable {
    /// The size of every register in bytes, and the alignment each one needs.
    private static let registerByteCount = MemoryLayout<UInt32>.size

    /// The size of the window in bytes.
    public let byteCount: Int

    /// The kernel's slot this capability names.
    package let slot: SlotName

    /// Where the window starts: device registers are mapped at their own addresses, aligned to a
    /// register's size.
    private let base: UInt

    /// The capability for `slot`, over the `byteCount` bytes of registers at `base`. Only the kernel
    /// makes one, for a window it claimed and mapped as device memory.
    package init(slot: SlotName, base: UInt, byteCount: Int) {
        self.slot = slot
        self.base = base
        self.byteCount = byteCount
    }

    deinit {
        KernelLink.services.close(slot)
    }

    /// The registers carry their own capability.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { registers, visit in visit(registers.slot) }
    }

    /// Reads the register `offset` bytes into the window, once.
    ///
    /// - Important: Traps when the register does not lie wholly inside the window or `offset` is not
    ///   a multiple of 4: a failed check in the domain's own code, which ends the domain alone.
    public func load(at offset: Int) -> UInt32 {
        let address = self.address(at: offset)

        // Valid because the address lies inside a device's register window, checked above, which
        // the kernel maps at itself as device memory, and is aligned for a 32-bit access.
        return unsafe VolatileMappedRegister<UInt32>(unsafeBitPattern: address).load()
    }

    /// Writes `value` to the register `offset` bytes into the window, once.
    ///
    /// - Important: Traps as ``load(at:)`` does.
    public func store(_ value: UInt32, at offset: Int) {
        let address = self.address(at: offset)

        // Valid for the same reason as in `load(at:)`.
        unsafe VolatileMappedRegister<UInt32>(unsafeBitPattern: address).store(value)
    }

    /// The address of the register `offset` bytes into the window; traps unless it lies wholly
    /// inside it and is aligned to a register's size.
    private func address(at offset: Int) -> UInt {
        precondition(
            offset >= 0 && offset <= byteCount - Self.registerByteCount && offset % Self.registerByteCount == 0,
            "a register must lie inside its window, aligned to its size")
        return base + UInt(offset)
    }
}
