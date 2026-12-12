import Platform
import Support

extension Machine {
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
            try LiveTranslation.mapAtItself(Platform.earlyConsoleRegisters, for: .device)
        } catch {
            halt()
        }
    }

    /// Takes the machine's memory: checks `ram`, the stretch the device tree describes, against
    /// the kernel's own place in it, and returns the memory the kernel owns from now on.
    ///
    /// `ram` is trimmed inward to page boundaries first. It must hold the device tree's window and
    /// the whole kernel image, and end within the kernel's 512 GiB region.
    ///
    /// - Throws: ``MemoryError``: ``MemoryError/ramNotDescribed`` for a nil `ram`,
    ///   ``MemoryError/ramDoesNotHoldTheKernel`` or ``MemoryError/outsideKernelRegion``. Nothing
    ///   was changed.
    /// - Context: Early boot, once: the grant is consumed.
    public static func adoptMemory(
        _ grant: consuming MemoryGrant,
        ram: Range<PhysicalAddress>?
    ) throws(MemoryError) -> KernelMemory {
        guard let ram, let usable = pages(inside: ram) else {
            throw .ramNotDescribed
        }

        guard usable.upperBound <= KernelMemory.kernelRegionEnd else {
            throw .outsideKernelRegion
        }

        guard contains(usable, MemoryMap.deviceTree), contains(usable, MemoryMap.kernelImage) else {
            throw .ramDoesNotHoldTheKernel
        }

        return KernelMemory()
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
