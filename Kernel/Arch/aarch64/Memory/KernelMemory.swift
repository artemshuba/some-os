import Support

/// The machine's memory as the kernel owns it: its page frames, and its address space, in which
/// drivers map their registers.
///
/// Made once, by ``Machine/adoptMemory(_:ram:)``, and owned by `kernelMain`, which lends it to the
/// drivers it brings up. Holding it is the right to add mappings to the kernel's live tables and to
/// take free frames. Every free frame is already mapped read-write at its own address, so a run's
/// bytes are usable at once (``memory(of:)``).
///
/// - Context: Thread context or early boot, one caller at a time. Never interrupt context.
@safe
public struct KernelMemory: ~Copyable, DeviceMemoryMapper {
    /// The end of the region the kernel maps itself in.
    static var kernelRegionEnd: PhysicalAddress { LiveTranslation.kernelRegionEnd }

    /// The frames of the RAM the device tree describes, with those the kernel, its device tree
    /// window and the allocator's own bitmap use taken for good. New tables come from here too.
    private var frames: PageFrameAllocator

    /// How many page frames the RAM holds, free or not.
    public var pageCount: Int { frames.frameCount }

    /// How many page frames are free.
    public var freePageCount: Int { frames.freeFrameCount }

    init(frames: consuming PageFrameAllocator) {
        self.frames = frames
    }

    /// Maps the pages that cover `addresses` as device memory, each at its own address, and makes the
    /// mapping visible before it returns. Pages already mapped as device memory stay as they are,
    /// so two devices in one page share it. New tables are page frames.
    ///
    /// - Throws: ``MappingError/outsideAddressSpace`` when the registers reach above 512 GiB, outside
    ///   the kernel's region; ``MappingError/alreadyMapped(_:)`` when a page is mapped as something
    ///   else, such as RAM; ``MappingError/outOfTableFrames`` when no frame is free.
    public mutating func mapDeviceMemory(_ addresses: Range<PhysicalAddress>) throws(MappingError) {
        try LiveTranslation.mapAtItself(addresses, for: .device, tablesFrom: &frames)
    }

    /// The lowest run of `count` free page frames, now the caller's.
    ///
    /// - Throws: ``PageFrameError``; nothing is taken then.
    public mutating func takePages(_ count: Int) throws(PageFrameError) -> PageFrameRun {
        try frames.allocate(count: count)
    }

    /// Takes `run`'s frames back.
    public mutating func returnPages(_ run: consuming PageFrameRun) {
        frames.free(run)
    }

    /// The bytes of `run`, which the kernel can read and write. Valid until the run is given back.
    ///
    /// - Important: Using the buffer after the run is returned is a use after free that nothing
    ///   checks: the caller keeps the run for as long as it uses the bytes.
    public func memory(of run: borrowing PageFrameRun) -> UnsafeMutableRawBufferPointer {
        let byteCount = Int(run.addresses.upperBound.rawValue - run.addresses.lowerBound.rawValue)

        // Valid because a run holds frames of RAM, all of which `adoptMemory` mapped read-write at
        // their own addresses, and frames are never at address zero on any board this kernel runs.
        return unsafe UnsafeMutableRawBufferPointer(
            start: UnsafeMutableRawPointer(bitPattern: UInt(run.first.rawValue)), count: byteCount)
    }

    /// An allocator for the frames of `ram`, every one taken, with its bitmap of `wordCount` words
    /// at `bitmap`: RAM the kernel has mapped read-write at its own address and gives to nothing
    /// else for as long as the kernel runs.
    static func frameAllocator(
        managing ram: Range<PhysicalAddress>,
        bitmapAt bitmap: PhysicalAddress,
        wordCount: Int
    ) -> PageFrameAllocator {
        guard let start = unsafe UnsafeMutablePointer<UInt64>(bitPattern: UInt(bitmap.rawValue)) else {
            preconditionFailure("the page frame bitmap cannot lie at address zero")
        }

        return unsafe PageFrameAllocator(
            managing: ram, bitmap: UnsafeMutableBufferPointer(start: start, count: wordCount))
    }
}
