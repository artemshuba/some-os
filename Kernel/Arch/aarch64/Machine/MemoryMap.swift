import ArchAssembly
import Support

/// Where the device tree's window, the kernel's image and the boot stack lie in physical memory, as
/// the linker placed them.
///
/// `Boot/kernel.ld` decides the addresses and `cpu.S` stores them as data. This is the only Swift
/// file that reads them; the rest of the kernel asks this type.
///
/// - Context: Any. The values are fixed when the image is linked.
enum MemoryMap {
    /// The memory the platform's loader leaves the device tree blob in, below the kernel image. The
    /// blob's own header says how much of it the blob fills.
    static var deviceTree: Range<PhysicalAddress> {
        PhysicalAddress(arch_device_tree_start)..<PhysicalAddress(arch_device_tree_end)
    }

    /// The whole kernel image: code, read-only data, data, zeroed data, the boot stack and, last,
    /// the fault stack.
    static var kernelImage: Range<PhysicalAddress> {
        PhysicalAddress(arch_kernel_image_start)..<PhysicalAddress(arch_kernel_image_end)
    }

    /// The stack `kernelMain` runs on. It grows down from its upper bound.
    static var bootStack: Range<PhysicalAddress> {
        PhysicalAddress(arch_boot_stack_bottom)..<PhysicalAddress(arch_boot_stack_top)
    }
}
