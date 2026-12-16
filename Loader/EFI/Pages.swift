/// A bounded view of identity-mapped EFI pages. The firmware owns the tree and the loader
/// owns every destination. No view may outlive its allocation.
/// - Context: Early boot. Only the EFI adapter constructs these views.
struct Pages: ByteSource {
    /// Physical start accepted by AllocatePages or checked against the EFI memory map.
    let base: UInt

    /// The number of readable bytes from the start.
    let byteCount: Int

    /// Supplies a byte to the same FDT reader the kernel uses.
    func byte(at offset: Int) -> UInt8 {
        precondition(offset >= 0 && offset < byteCount)
        // The entire extent is backed by readable pages.
        return unsafe pointer.load(fromByteOffset: offset, as: UInt8.self)
    }

    /// The boot volume remains open only through the read. These separate pages hold its bytes.
    func plan(_ board: BootLayout, copy: Bool) -> Bool {
        // The page allocation stays live throughout both passes. Destinations are disjoint.
        let bytes = unsafe RawSpan(_unsafeStart: pointer, byteCount: byteCount)
        return KernelFile.plan(bytes, for: board) { segment in
            if copy && segment.fileBytes != 0 {
                let destination = Pages(base: segment.address, byteCount: segment.fileBytes)
                destination.copy(from: self, offset: segment.offset)
            }
        }
    }

    /// Copies exactly the destination length, preserving adjacent segments on shared pages.
    func copy(from source: Pages, offset: Int = 0) {
        precondition(offset >= 0 && offset <= source.byteCount - byteCount)
        // The caller holds non-overlapping source and destination reservations of these sizes.
        unsafe pointer.copyMemory(from: source.pointer.advanced(by: offset), byteCount: byteCount)
    }

    /// Initializes a complete reserved window, including all holes and the zero-fill tail.
    func fill(_ value: UInt8) {
        // Only a window claimed by this loader is writable.
        unsafe pointer.initializeMemory(as: UInt8.self, repeating: value, count: byteCount)
    }

    /// Stores one little-endian v1 header field in the reserved page.
    func set(_ offset: Int, _ value: UInt32) {
        precondition(offset >= 0 && offset <= byteCount - MemoryLayout<UInt32>.size)
        // All header fields are four-byte aligned within the page.
        unsafe pointer.storeBytes(of: value, toByteOffset: offset, as: UInt32.self)
    }

    /// Checks the FDT's structure and the board's single memory bank. DTSpec v0.4 §§5.2–5.4.
    /// This board needs no reserved-memory subtrees. Refuse them until the kernel handles them.
    func acceptsTree(_ board: BootLayout) -> Bool {
        guard let tree = try? DeviceTree(self), let ram = tree.memory,
            ram.lowerBound.rawValue == board.tree, ram.upperBound.rawValue >= board.entry + board.slotBytes
        else { return false }

        var children = tree.root.children
        while let child = children.next() {
            if child.name == "reserved-memory" { return false }
        }

        // The header passed the reader. Each reservation is a big-endian address/size pair.
        let bytes = unsafe RawSpan(_unsafeStart: pointer, byteCount: byteCount)
        var at = Int(bytes.littleEndian(fromByteOffset: 16, as: UInt32.self).bigEndian)
        let structure = Int(bytes.littleEndian(fromByteOffset: 8, as: UInt32.self).bigEndian)
        guard at >= 40, at % 8 == 0, structure <= byteCount else { return false }

        while at <= structure - 16 {
            let start = bytes.littleEndian(fromByteOffset: at, as: UInt.self).bigEndian
            let length = bytes.littleEndian(fromByteOffset: at + 8, as: UInt.self).bigEndian
            if start == 0 && length == 0 { return true }

            guard length <= UInt.max - start,
                start >= board.entry + board.slotBytes || start + length <= board.tree
            else { return false }
            at += 16
        }

        return false
    }

    private var pointer: UnsafeMutableRawPointer {
        // UEFI maps allocations at their physical addresses. No allocation here starts at zero.
        guard let address = unsafe UnsafeMutableRawPointer(bitPattern: base) else { preconditionFailure() }
        return unsafe address
    }
}
