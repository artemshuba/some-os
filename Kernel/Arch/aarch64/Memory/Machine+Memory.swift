import Platform
import Support

extension Machine {
    /// The size of one word of the page frame bitmap.
    private static let bytesPerWord = UInt64(MemoryLayout<UInt64>.size)

    /// Maps the platform's early console registers as device memory, at their own addresses, with
    /// tables from the boot pool. Calling it again does nothing.
    ///
    /// Until it returns no console works: `boot.S` maps only the kernel's own memory. It cannot
    /// report a failure, because the console is what reports, so it halts and the boot test sees a
    /// hang. The registers lie in the first 512 GiB on every board this kernel supports, and the
    /// pool has room for their tables, so it does not fail.
    ///
    /// - Context: Early boot, the first statement of `kernelMain`.
    public static func prepareEarlyConsole() {
        do {
            var pool = BootTablePool()
            try LiveTranslation.mapAtItself(Platform.earlyConsoleRegisters, for: .device, tablesFrom: &pool)
        } catch {
            halt()
        }
    }

    /// Takes the machine's memory: checks `ram`, the stretch the device tree describes, against the
    /// kernel's own place in it, maps the rest of it, and returns the memory the kernel owns from now
    /// on.
    ///
    /// `ram` is trimmed inward to page boundaries first. It must hold the device tree's window and
    /// the whole kernel image and end within the kernel's 512 GiB region. EFI builds also require
    /// the loader's final map and exclude firmware and tree reservations. In direct boots, RAM outside the
    /// window and the image is free: it is mapped read-write at its own address, the frame bitmap
    /// is put at the start of the larger free stretch, and every other free frame is released to
    /// the allocator. The image, the window and the bitmap are thus never handed out.
    ///
    /// - Throws: ``MemoryError``: ``MemoryError/ramNotDescribed`` for a nil `ram`,
    ///   ``MemoryError/ramDoesNotHoldTheKernel``, ``MemoryError/outsideKernelRegion``,
    ///   ``MemoryError/mapping(_:)`` when the boot pool cannot hold the tables free RAM needs, or
    ///   ``MemoryError/noRoomForFrameBitmap``.
    /// - Context: Early boot, once: the grant is consumed.
    public static func adoptMemory(
        _ grant: consuming MemoryGrant,
        ram: Range<PhysicalAddress>?
    ) throws(MemoryError) -> KernelMemory {
        let usable = try checkedRAM(ram)
        #if EFI_KERNEL
            return try adoptFirmwareMemory(usable)
        #else

            // The window and the image are the kernel's, with anything between them: `kernel.ld` puts
            // the window wholly below the image, and on `virt` the two touch.
            let below = usable.lowerBound..<MemoryMap.deviceTree.lowerBound
            let above = MemoryMap.kernelImage.upperBound..<usable.upperBound
            try mapFreeMemory(below)
            try mapFreeMemory(above)

            // The bitmap goes where there is most room. Its pages stay taken, like the image's.
            let home = byteCount(of: below) >= byteCount(of: above) ? below : above
            let wordCount = PageFrameAllocator.bitmapWordCount(managing: usable)

            guard let bitmapEnd = PageGeometry.roundUp(home.lowerBound.rawValue + UInt64(wordCount) * bytesPerWord),
                bitmapEnd <= home.upperBound.rawValue
            else {
                throw .noRoomForFrameBitmap
            }

            var frames = KernelMemory.frameAllocator(managing: usable, bitmapAt: home.lowerBound, wordCount: wordCount)
            frames.release(home == below ? above : below)
            frames.release(PhysicalAddress(bitmapEnd)..<home.upperBound)
            return KernelMemory(frames: frames)
        #endif
    }

    /// The disk the system was loaded from. Without a firmware loader there is none; with one, its handoff
    /// says which, or that it could not tell.
    ///
    /// - Context: Early boot, after ``adoptMemory(_:ram:)`` accepted the same `ram` and handoff.
    public static func bootDisk(ram: Range<PhysicalAddress>?) -> BootDisk {
        #if EFI_KERNEL
            guard let usable = try? checkedRAM(ram), let device = firmwarePlan(for: usable)?.bootDevice else {
                return .unnamed
            }

            return .at(device)
        #else
            return .none
        #endif
    }

    #if EFI_KERNEL
        /// The loader's handoff for `ram`, checked whole; nil when anything in it is wrong.
        private static func firmwarePlan(for ram: Range<PhysicalAddress>) -> FirmwareMemory<DeviceTreeBlob>? {
            FirmwareMemory(
                DeviceTreeBlob(), header: MemoryMap.firmwareHeaderOffset, ram: ram,
                imageBytes: MemoryMap.imageSlotBytes)
        }

        /// Map only the runs that can become free. No frame or bitmap writes until the entire
        /// handoff is valid, the bitmap has a home and every required mapping succeeded.
        private static func adoptFirmwareMemory(
            _ ram: Range<PhysicalAddress>
        ) throws(MemoryError) -> KernelMemory {
            let window = MemoryMap.deviceTree
            guard ram.lowerBound == window.lowerBound, window.upperBound == MemoryMap.kernelImage.lowerBound,
                let plan = firmwarePlan(for: ram)
            else { throw .invalidFirmwareMemory }

            let words = PageFrameAllocator.bitmapWordCount(managing: ram)
            guard let bitmap = plan.bitmapHome(bytes: UInt64(words) * bytesPerWord) else {
                throw .noRoomForFrameBitmap
            }

            var cursor = ram.lowerBound
            while let run = plan.nextRun(from: cursor) {
                try mapFreeMemory(run)
                cursor = run.upperBound
            }

            var frames = KernelMemory.frameAllocator(managing: ram, bitmapAt: bitmap.lowerBound, wordCount: words)
            cursor = ram.lowerBound
            while let run = plan.nextRun(from: cursor) {
                let first = run.lowerBound == bitmap.lowerBound ? bitmap.upperBound : run.lowerBound
                if first < run.upperBound { frames.release(first..<run.upperBound) }
                cursor = run.upperBound
            }

            return KernelMemory(frames: frames)
        }
    #endif

    /// `ram` trimmed inward to pages, checked against the kernel's place in it.
    private static func checkedRAM(_ ram: Range<PhysicalAddress>?) throws(MemoryError) -> Range<PhysicalAddress> {
        guard let ram, let usable = pages(inside: ram) else {
            throw .ramNotDescribed
        }

        guard usable.upperBound <= KernelMemory.identityRegionEnd else {
            throw .outsideKernelRegion
        }

        guard contains(usable, MemoryMap.deviceTree), contains(usable, MemoryMap.kernelImage) else {
            throw .ramDoesNotHoldTheKernel
        }

        return usable
    }

    /// Maps `range`, free RAM, read-write at its own address, with tables from the boot pool.
    private static func mapFreeMemory(_ range: Range<PhysicalAddress>) throws(MemoryError) {
        var pool = BootTablePool()

        do {
            try LiveTranslation.mapAtItself(range, for: .data, tablesFrom: &pool)
        } catch {
            throw .mapping(error)
        }
    }

    /// The size of `range` in bytes.
    private static func byteCount(of range: Range<PhysicalAddress>) -> UInt64 {
        range.upperBound.rawValue - range.lowerBound.rawValue
    }

    /// The whole pages inside `range`, or nil when it holds none.
    private static func pages(inside range: Range<PhysicalAddress>) -> Range<PhysicalAddress>? {
        guard let start = PageGeometry.roundUp(range.lowerBound.rawValue) else {
            return nil
        }

        let end = PageGeometry.roundDown(range.upperBound.rawValue)
        return start < end ? PhysicalAddress(start)..<PhysicalAddress(end) : nil
    }

    /// Whether `outer` holds all of `inner`.
    private static func contains(_ outer: Range<PhysicalAddress>, _ inner: Range<PhysicalAddress>) -> Bool {
        outer.lowerBound <= inner.lowerBound && inner.upperBound <= outer.upperBound
    }
}
