import ArchAssembly
import Support

/// Where the device tree's window, the kernel's image, its parts and its stacks lie, as the linker
/// placed them. The kernel maps itself at these addresses, so each is both physical and virtual.
/// And where the thread stacks lie, the one part of the kernel's region not mapped at itself.
///
/// `Boot/kernel.ld` decides the image's addresses and `cpu.S` stores them as data. This is the only
/// Swift file that reads them, and the only one that names the thread-stack region's place; the
/// rest of the kernel asks this type.
///
/// - Context: Any. The values are fixed when the image is linked.
enum MemoryMap {
    /// Offset of the handoff page inside the read-only tree block, from memory-map.ld.
    static var firmwareHeaderOffset: Int { Int(arch_efi_header_offset) }

    /// Bytes reserved by firmware starting at the kernel entry.
    static var imageSlotBytes: UInt64 { arch_image_slot_size }

    /// The end of the region the kernel maps itself in: the 512 GiB that entry 0 of the level 0
    /// table covers (Arm DDI 0487 M.d, D8.2, Table D8-16). The rest of the lower half is left for
    /// other address spaces.
    private static let kernelRegionEnd: UInt64 = 1 << 39

    /// The size of the thread-stack region: one gigabyte, the last of the kernel's region.
    private static let threadStackRegionByteCount: UInt64 = 1 << 30

    /// The thread-stack region, `[511 GiB, 512 GiB)`: slots of a guard and a stack each
    /// (``ThreadStackLayout``), whose stacks are page frames mapped there one slot at a time. RAM
    /// and device registers, which the kernel maps at their own addresses, must lie below it.
    static let threadStacks =
        VirtualAddress(kernelRegionEnd - threadStackRegionByteCount)..<VirtualAddress(kernelRegionEnd)

    /// The memory the platform's loader leaves the device tree blob in, below the kernel image. The
    /// blob's own header says how much of it the blob fills.
    static var deviceTree: Range<PhysicalAddress> {
        PhysicalAddress(arch_device_tree_start)..<PhysicalAddress(arch_device_tree_end)
    }

    /// The whole kernel image: code, read-only data, data, zeroed data, the boot tables, the boot
    /// stack and, last, the fault stack, each stack above its guard page.
    static var kernelImage: Range<PhysicalAddress> {
        PhysicalAddress(arch_kernel_image_start)..<PhysicalAddress(arch_kernel_image_end)
    }

    /// The stack `kernelMain` runs on. It grows down from its upper bound.
    static var bootStack: Range<PhysicalAddress> {
        PhysicalAddress(arch_boot_stack_bottom)..<PhysicalAddress(arch_boot_stack_top)
    }

    /// The kernel's code, mapped read-execute. Starts and ends on a page.
    static var code: Range<PhysicalAddress> {
        PhysicalAddress(arch_code_start)..<PhysicalAddress(arch_code_end)
    }

    /// The kernel's read-only data, mapped read-only and never executable. Starts and ends on a page.
    static var constants: Range<PhysicalAddress> {
        PhysicalAddress(arch_constants_start)..<PhysicalAddress(arch_constants_end)
    }

    /// The kernel's writable data: initialized data, the global offset table, the zeroed data and the
    /// boot table pool, mapped read-write and never executable. Starts and ends on a page.
    static var data: Range<PhysicalAddress> {
        PhysicalAddress(arch_data_start)..<PhysicalAddress(arch_data_end)
    }

    /// The stack faults on `core` are reported on. It grows down from its upper bound, `core`'s
    /// number plus one strides above the first one's guard.
    static func faultStack(of core: CoreIndex) -> Range<PhysicalAddress> {
        let top = arch_fault_stacks_start + UInt64(core.rawValue + 1) * arch_fault_stack_stride
        return PhysicalAddress(top - arch_fault_stack_size)..<PhysicalAddress(top)
    }

    /// The unmapped page below the boot stack, which an overflow of it reaches first.
    static var bootStackGuard: Range<PhysicalAddress> {
        page(below: bootStack.lowerBound)
    }

    /// The unmapped page below `core`'s fault stack, which an overflow of it reaches first.
    static func faultStackGuard(of core: CoreIndex) -> Range<PhysicalAddress> {
        page(below: faultStack(of: core).lowerBound)
    }

    /// The pool of table pages the boot tables come from, inside `data`.
    static var bootTables: Range<PhysicalAddress> {
        PhysicalAddress(arch_boot_tables_start)..<PhysicalAddress(arch_boot_tables_end)
    }

    /// How many of the pool's first pages the boot stub filled.
    static var bootTablesUsedByStub: Int {
        Int(arch_boot_tables_used_by_stub)
    }

    /// The page that ends at `address`, which is on a page.
    private static func page(below address: PhysicalAddress) -> Range<PhysicalAddress> {
        PhysicalAddress(address.rawValue - PageGeometry.pageByteCount)..<address
    }
}
