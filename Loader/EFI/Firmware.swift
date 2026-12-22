/// AArch64 UEFI 2.11, §§4, 7, 9 and 12. Handles and physical addresses are one native word.
/// Only firmware-provided pointers and the loader's own pages may enter this adapter.
/// - Context: Early boot, before ExitBootServices succeeds.
struct Firmware {
    /// EFI_HANDLE_PROTOCOL, §7.3.7. The GUID and result are borrowed for one call.
    private typealias ProtocolQuery = @convention(c) (UInt, UInt, UnsafeMutablePointer<UInt>) -> UInt

    /// The caller's handle, required with the final map key.
    let image: UInt

    /// EFI_SYSTEM_TABLE, §4.3.
    let table: UInt

    /// EFI_BOOT_SERVICES, §4.4. The table header precedes its function pointers.
    let boot: UInt

    /// Reject a mismatched system table before calling even its console.
    init?(image: UInt, system: UInt) {
        guard system != 0, Self.word(system, 0) == 0x5453595320494249 else { return nil }

        self.image = image
        table = system
        boot = Self.word(system, 96)
        guard boot != 0, Self.word(boot, 0) == 0x56524553544f4f42 else { return nil }
    }

    /// Reads an aligned 64-bit field from a firmware table or a checked page buffer.
    static func word(_ base: UInt, _ offset: Int) -> UInt {
        // Tables have the aligned AArch64 layouts specified in UEFI 2.11.
        guard let pointer = unsafe UnsafeRawPointer(bitPattern: base) else { return 0 }

        return unsafe pointer.load(fromByteOffset: offset, as: UInt.self)
    }

    /// Calls `body` with `count` bytes of a firmware structure that need not be aligned. The caller knows
    /// that the structure is that long.
    static func withBytes<Result>(at base: UInt, count: Int, _ body: (RawSpan) -> Result) -> Result? {
        guard let pointer = unsafe UnsafeRawPointer(bitPattern: base) else { return nil }

        // Boot services keep the structure live and unchanged during the call.
        let bytes = unsafe RawSpan(_unsafeStart: pointer, byteCount: count)
        return body(bytes)
    }

    /// Reads a function pointer whose signature is supplied at the protocol call site.
    static func function<T>(_ table: UInt, _ offset: Int) -> T {
        // Firmware owns the live protocol table. All the callbacks have C calling convention.
        unsafe unsafeBitCast(word(table, offset), to: T.self)
    }

    /// The interface for a GUID stored as two little-endian words.
    func interface(on handle: UInt, guid: (UInt, UInt)) -> UInt? {
        // HandleProtocol borrows the GUID and the output slot, both on this stack.
        let query: ProtocolQuery = unsafe Self.function(boot, 152)
        var result: UInt = 0

        // Two contiguous words have the wire layout of EFI_GUID. The query is synchronous.
        let status = withUnsafePointer(to: guid) { pointer in
            unsafe query(handle, UInt(bitPattern: pointer), &result)
        }

        return status == 0 && result != 0 ? result : nil
    }

    /// The configuration table's FDT pointer, looked up again after closing the kernel file.
    func deviceTree() -> UInt? {
        let count = Self.word(table, 104)
        let entries = Self.word(table, 112)
        guard count <= 1024, entries != 0 else { return nil }

        // EFI_CONFIGURATION_TABLE is a GUID and a pointer. DTB_TABLE_GUID, UEFI 2.11 §4.6.
        for index in 0..<count {
            let at = Int(index) * 24
            if Self.word(entries, at) == 0x41a5f19cb1b621d5,
                Self.word(entries, at + 8) == 0xe0aa692c15d90b83
            {
                return Self.word(entries, at + 16)
            }
        }

        return nil
    }

    /// Writes a bounded ASCII diagnostic to ConOut (EFI_SIMPLE_TEXT_OUTPUT_PROTOCOL).
    func line(_ message: StaticString, prefix: StaticString? = nil) {
        let console = Self.word(table, 64)
        guard console != 0 else { return }

        let send: @convention(c) (UInt, UInt) -> UInt = Self.function(console, 8)
        func emit(_ byte: UInt8) {
            var pair = (UInt16(byte), UInt16(0))

            // OutputString borrows the two UTF-16 code units until the call returns.
            _ = withUnsafePointer(to: &pair) { send(console, UInt(bitPattern: $0)) }
        }

        func write(_ text: StaticString) {
            text.withUTF8Buffer { bytes in
                for index in 0..<bytes.count {
                    // A static literal is live and immutable for the whole call.
                    emit(unsafe bytes[index])
                }
            }
        }

        if let prefix { write(prefix) }
        write(message)
        emit(13)
        emit(10)
    }

    /// EFI_SET_WATCHDOG_TIMER. Firmware's boot watchdog must not interrupt the handoff.
    func disableWatchdog() -> Bool {
        let set: @convention(c) (UInt, UInt, UInt, UInt) -> UInt = Self.function(boot, 256)
        return set(0, 0, 0, 0) == 0
    }

    /// Claim whole EfiLoaderData pages, with AllocateAddress for a fixed reservation (UEFI §7.2).
    func allocate(_ count: UInt, at requested: UInt? = nil) -> UInt? {
        // AllocatePages borrows one physical address, both input and output.
        let claim: @convention(c) (UInt32, UInt32, UInt, UnsafeMutablePointer<UInt>) -> UInt = unsafe Self.function(
            boot, 40)
        var base = requested ?? 0
        guard unsafe claim(requested == nil ? 0 : 2, 2, count, &base) == 0 else { return nil }

        if base == 0 || (requested != nil && requested != base) {
            release(base, count)
            return nil
        }

        return base
    }

    /// Give a complete allocation back while boot services are live.
    func release(_ base: UInt, _ count: UInt) {
        let free: @convention(c) (UInt, UInt) -> UInt = Self.function(boot, 48)
        _ = free(base, count)
    }
}
