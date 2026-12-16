/// The read-only volume of the running EFI image, UEFI 2.11 §§9.1, 13.4 and 13.5.
enum Volume {
    /// EFI_FILE_PROTOCOL.Open, with a pointer to a NUL-terminated CHAR16 name.
    private typealias Open = @convention(c) (UInt, UnsafeMutablePointer<UInt>, UInt, UInt, UInt) -> UInt

    /// Maximum fixture or kernel file including symbols, in bytes.
    private static let limit: UInt = 16 << 20

    /// The contents of the kernel file in temporary pages. The caller frees them before exit.
    struct Contents: ~Copyable {
        /// Start of the loader-owned allocation.
        let address: UInt

        /// Actual file length independent of the page rounding.
        let length: UInt

        /// Number of EFI pages owned.
        let pages: UInt
    }

    /// Opens the device that supplied this image. Every successful Open has a matching Close.
    static func readKernel(_ firmware: Firmware) -> Contents? {
        let loadedImage: (UInt, UInt) = (0x11d295625b1b31a1, 0x3b7269c9a0003f8e)
        let filesystem: (UInt, UInt) = (0x11d26459964e5b22, 0x3b7269c9a000398e)
        guard let loaded = firmware.interface(on: firmware.image, guid: loadedImage),
            let volume = firmware.interface(on: Firmware.word(loaded, 24), guid: filesystem)
        else { return nil }

        // The firmware returns the root through a pointer borrowed for this call alone.
        let openVolume: @convention(c) (UInt, UnsafeMutablePointer<UInt>) -> UInt = unsafe Firmware.function(volume, 8)
        var root: UInt = 0
        guard unsafe openVolume(volume, &root) == 0, root != 0 else { return nil }
        defer { close(root) }

        // EFI_FILE_PROTOCOL.Open on the live root, with the returned child closed below.
        let open: Open = unsafe Firmware.function(root, 8)
        var file: UInt = 0
        let name: StaticString = "\\SOMEOS\\KERNEL.ELF"
        var path = InlineArray<32, UInt16>(repeating: 0)

        // The literal is ASCII. Leave one zero after its last character.
        guard name.utf8CodeUnitCount < path.count else { return nil }
        name.withUTF8Buffer { bytes in
            for index in 0..<bytes.count {
                path[index] = UInt16(unsafe bytes[index])
            }
        }

        // Open reads the name synchronously and never retains the stack buffer.
        let status = withUnsafePointer(to: &path) { unsafe open(root, &file, UInt(bitPattern: $0), 1, 0) }
        guard status == 0, file != 0 else { return nil }
        defer { close(file) }

        return read(file, firmware)
    }

    private static func close(_ handle: UInt) {
        let closeFile: @convention(c) (UInt) -> UInt = Firmware.function(handle, 16)
        _ = closeFile(handle)
    }

    private static func read(_ file: UInt, _ firmware: Firmware) -> Contents? {
        // The EFI file protocol borrows the position and byte count for one call each.
        let seek: @convention(c) (UInt, UInt) -> UInt = Firmware.function(file, 56)
        let position: @convention(c) (UInt, UnsafeMutablePointer<UInt>) -> UInt = unsafe Firmware.function(file, 48)
        let receive: @convention(c) (UInt, UnsafeMutablePointer<UInt>, UInt) -> UInt = unsafe Firmware.function(
            file, 32)
        var length: UInt = 0

        // SetPosition(~0) asks for EOF. Bound the length before rounding it up.
        guard seek(file, .max) == 0, unsafe position(file, &length) == 0,
            length > 0, length <= limit, seek(file, 0) == 0
        else { return nil }

        let pages = (length + BootLayout.pageBytes - 1) / BootLayout.pageBytes
        guard let address = firmware.allocate(pages) else { return nil }

        let complete = FileRead.complete(length: length) { offset, capacity in
            // The allocated buffer covers the entire request, including this remaining suffix.
            var chunk = capacity
            return unsafe receive(file, &chunk, address + offset) == 0 ? chunk : nil
        }

        guard complete else {
            firmware.release(address, pages)
            return nil
        }

        return Contents(address: address, length: length, pages: pages)
    }
}
