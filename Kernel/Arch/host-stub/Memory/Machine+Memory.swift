import Platform
import Support

/// The stub of the memory half of `Machine` (`Kernel/Arch/aarch64/Memory/Machine+Memory.swift`).
extension Machine {
    public static func prepareEarlyConsole() {
        notHosted()
    }

    public static func adoptMemory(
        _ grant: consuming MemoryGrant,
        ram: Range<PhysicalAddress>?
    ) throws(MemoryError) -> KernelMemory {
        notHosted()
    }

    public static func bootDisk(ram: Range<PhysicalAddress>?) -> BootDisk {
        notHosted()
    }
}
