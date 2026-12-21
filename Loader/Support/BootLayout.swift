/// The board's two contiguous reservations, derived from the linker symbols at build time.
struct BootLayout {
    /// UEFI 2.11 §7.2 defines page counts in units of 4 KiB.
    static let pageBytes: UInt = 4096

    /// Physical start of the tree and handoff block.
    let tree: UInt

    /// First instruction and start of the kernel slot.
    let entry: UInt

    /// Number of bytes reserved for the image, including its zeroed tail.
    let slotBytes: UInt

    /// Offset in the tree block of the someOS handoff header.
    let headerOffset: UInt

    /// One header page precedes the final descriptor array.
    var mapOffset: UInt { headerOffset + Self.pageBytes }

    /// How many bytes a map may occupy without touching the kernel.
    var mapCapacity: UInt { entry - tree - mapOffset }
}
