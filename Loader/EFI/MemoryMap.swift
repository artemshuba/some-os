/// One EFI GetMemoryMap result. The key is valid only until the next firmware allocation.
/// - Context: Early boot, in a caller-provided page buffer.
struct MemoryMap {
    /// UEFI 2.11 §7.2.3. The last three outputs describe the key, stride and format.
    private typealias GetMap =
        @convention(c) (
            UnsafeMutablePointer<UInt>, UInt, UnsafeMutablePointer<UInt>,
            UnsafeMutablePointer<UInt>, UnsafeMutablePointer<UInt32>
        ) -> UInt

    /// The caller's page buffer.
    let base: UInt

    /// Exclusive length of the returned descriptor array in bytes.
    let length: UInt

    /// EFI's descriptor stride including any padding.
    let stride: UInt

    /// Opaque value for ExitBootServices.
    let key: UInt

    /// Read directly into the handoff area. A larger map is a refusal.
    init?(_ firmware: Firmware, into address: UInt, capacity: UInt) {
        // The live boot table owns GetMemoryMap. It borrows the four outputs and page buffer.
        let read: GetMap = unsafe Firmware.function(firmware.boot, 56)
        var bytes = capacity
        var token: UInt = 0
        var step: UInt = 0
        var version: UInt32 = 0
        guard unsafe read(&bytes, address, &token, &step, &version) == 0,
            version == 1, step >= 40, step % 8 == 0, bytes > 0, bytes <= capacity, bytes % step == 0
        else { return nil }

        base = address
        length = bytes
        stride = step
        key = token
    }

    /// Checks the header before trusting totalsize. On this board the FDT is in one RAM descriptor.
    func tree(_ firmware: Firmware, board: BootLayout) -> Pages? {
        guard let address = firmware.deviceTree(), address != 0, address % 8 == 0 else { return nil }

        var at: UInt = 0
        while at < length {
            let item = base + at
            at += stride

            // EFI_MEMORY_DESCRIPTOR v1, §7.2.3. Only directly readable RAM types on this board.
            let kind = Firmware.word(item, 0) & 0xffffffff
            let start = Firmware.word(item, 8)
            let pages = Firmware.word(item, 24)
            guard (1...7).contains(kind) || kind == 9 || kind == 10, address >= start,
                pages <= (UInt.max - start) / BootLayout.pageBytes
            else { continue }

            let end = start + pages * BootLayout.pageBytes
            guard address <= end, end - address >= 40 else { continue }

            let header = Firmware.word(address, 0).bigEndian
            let size = header & 0xffffffff
            #if TEST_SMALL_TREE
                let limit: UInt = 1 << 20
            #else
                let limit = board.headerOffset
            #endif
            guard header >> 32 == 0xd00dfeed, size >= 40, size <= limit, size <= end - address,
                address + size <= board.tree || address >= board.entry + board.slotBytes
            else { return nil }

            let source = Pages(base: address, byteCount: Int(size))
            return source.acceptsTree(board) ? source : nil
        }

        return nil
    }
}
