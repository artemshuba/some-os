/// The firmware entry receives the image handle and EFI_SYSTEM_TABLE (UEFI 2.11 §4.1).
/// - Context: Early boot. Only a failure before ExitBootServices may return.
@c(efi_main)
public func start(_ image: UInt, _ system: UInt) -> UInt {
    let loadError: UInt = (1 << 63) | 1
    guard let firmware = Firmware(image: image, system: system) else { return loadError }

    firmware.line(": Swift UEFI loader", prefix: SystemIdentity.name)
    let reason = Loader(firmware: firmware, board: .board).boot()
    firmware.line(reason)
    return loadError
}

/// The lifetime of the two destination reservations. An early refusal releases all pages.
/// - Context: Early boot, on the boot processor only.
struct Loader {
    /// The firmware interface, valid up to the final call pair.
    let firmware: Firmware

    /// The kernel linker layout shared with the board.
    let board: BootLayout

    /// Returns only to report a refusal while the EFI console is still available.
    func boot() -> StaticString {
        guard entry_level() == 4, firmware.disableWatchdog() else { return "loader: unsupported entry" }
        guard let file = Volume.readKernel(firmware) else { return "loader: kernel missing or unreadable" }

        let source = Pages(base: file.address, byteCount: Int(file.length))
        guard source.plan(board, copy: false) else {
            firmware.release(file.address, file.pages)
            return "loader: incompatible kernel"
        }

        guard preflight() else {
            firmware.release(file.address, file.pages)
            return "loader: invalid firmware map or tree"
        }

        #if TEST_BUSY
            guard let blocker = firmware.allocate(1, at: board.entry) else {
                firmware.release(file.address, file.pages)
                return "loader: injection failed"
            }
            defer { firmware.release(blocker, 1) }
        #endif

        let lower = (board.entry - board.tree) / BootLayout.pageBytes
        let upper = board.slotBytes / BootLayout.pageBytes
        guard let tree = firmware.allocate(lower, at: board.tree) else {
            firmware.release(file.address, file.pages)
            return "loader: memory busy"
        }
        defer { firmware.release(tree, lower) }

        guard let kernel = firmware.allocate(upper, at: board.entry) else {
            firmware.release(file.address, file.pages)
            return "loader: memory busy"
        }
        defer { firmware.release(kernel, upper) }

        #if TEST_GUARD
            // Leave this page allocated across ExitBootServices. The host checks it after boot.
            guard let guardPage = firmware.allocate(1, at: kernel + board.slotBytes) else {
                firmware.release(file.address, file.pages)
                return "loader: guard unavailable"
            }
            defer { firmware.release(guardPage, 1) }
            Pages(base: guardPage, byteCount: Int(BootLayout.pageBytes)).fill(0x5a)
        #endif

        let error = install(source, at: kernel)
        firmware.release(file.address, file.pages)
        if let error { return error }

        return prepareHandoff(at: tree)
    }

    /// The caller owns both reservations. Only tests deliberately dirty the destination and guards.
    private func install(_ source: Pages, at kernel: UInt) -> StaticString? {
        let image = Pages(base: kernel, byteCount: Int(board.slotBytes))
        #if TEST_DIRTY
            guard let guardPage = firmware.allocate(1, at: kernel + board.slotBytes) else {
                return "loader: guard unavailable"
            }
            let sentinel = Pages(base: guardPage, byteCount: Int(BootLayout.pageBytes))
            sentinel.fill(0x5a)
            let below = Pages(base: kernel - BootLayout.pageBytes, byteCount: Int(BootLayout.pageBytes))
            below.fill(0x5a)
        #endif
        #if TEST_DIRTY || TEST_SKIP_ZERO
            image.fill(0xa5)
        #endif
        #if !TEST_SKIP_ZERO
            image.fill(0)
        #endif
        let loaded = source.plan(board, copy: true)
        #if TEST_DIRTY
            let intact = (0..<sentinel.byteCount).allSatisfy {
                sentinel.byte(at: $0) == 0x5a && below.byte(at: $0) == 0x5a
            }
            firmware.release(guardPage, 1)
            guard intact else { return "loader: crossed slot boundary" }
            firmware.line("loader: guards intact")
        #endif
        return loaded ? nil : "loader: kernel changed"
    }

    private func prepareHandoff(at tree: UInt) -> StaticString {
        Pages(base: tree, byteCount: Int(board.entry - tree)).fill(0)
        let mapAddress = tree + board.mapOffset
        guard let map = MemoryMap(firmware, into: mapAddress, capacity: board.mapCapacity),
            let blob = map.tree(firmware, board: board)
        else { return "loader: invalid device tree" }

        Pages(base: tree, byteCount: blob.byteCount).copy(from: blob)
        #if TEST_UNNAMED_DISK
            let bootDevice: UInt64? = nil
        #else
            let bootDevice = BootDevice.transportAddress(firmware)
        #endif
        firmware.line("loader: ELF loaded, preparing final memory map")
        return leaveFirmware(mapAddress, treeBytes: UInt32(blob.byteCount), bootDevice: bootDevice)
    }

    private func preflight() -> Bool {
        let pages = board.mapCapacity / BootLayout.pageBytes
        guard let scratch = firmware.allocate(pages) else { return false }
        defer { firmware.release(scratch, pages) }

        guard let map = MemoryMap(firmware, into: scratch, capacity: board.mapCapacity) else { return false }
        return map.tree(firmware, board: board) != nil
    }

    private func leaveFirmware(_ address: UInt, treeBytes: UInt32, bootDevice: UInt64?) -> StaticString {
        let exit: @convention(c) (UInt, UInt) -> UInt = Firmware.function(firmware.boot, 232)
        let invalidParameter: UInt = (1 << 63) | 2
        let header = Pages(base: board.tree + board.headerOffset, byteCount: Int(BootLayout.pageBytes))

        // someOS handoff v2. The rest of the header page stays zero, and so does a boot device with no
        // virtio-mmio transport.
        header.set(0, 0x454d4f53)
        header.set(4, 0x544f4f42)
        header.set(8, 2)
        header.set(12, UInt32(BootLayout.pageBytes))
        header.set(16, treeBytes)
        header.set(20, 1)
        header.set(32, UInt32(truncatingIfNeeded: bootDevice ?? 0))
        header.set(36, UInt32(truncatingIfNeeded: (bootDevice ?? 0) >> 32))
        #if TEST_BAD_HEADER
            header.set(8, 1)
        #endif

        // UEFI 2.11 §7.4.6. After the first attempt only the map/exit pair remains usable.
        for attempt in 0..<3 {
            #if TEST_SMALL_MAP
                let capacity: UInt = 1
            #else
                let capacity = board.mapCapacity
            #endif
            guard let map = MemoryMap(firmware, into: address, capacity: capacity) else {
                if attempt == 0 { return "loader: final memory map refused" }
                exit_stop(1)
            }

            header.set(24, UInt32(map.stride))
            header.set(28, UInt32(map.length))
            #if TEST_STALE
                let key = attempt == 0 ? map.key ^ 1 : map.key
            #elseif TEST_ALWAYS_STALE
                let key = map.key ^ 1
            #else
                let key = map.key
            #endif
            let status = exit(firmware.image, key)
            if status == 0 {
                #if TEST_STALE
                    if attempt != 1 { exit_stop(4) }
                #endif
                enter_kernel(board.entry)
            }
            if status != invalidParameter { exit_stop(2) }
        }

        exit_stop(3)
    }
}
