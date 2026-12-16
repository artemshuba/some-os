import Support

/// The machine's memory as the kernel owns it: its page frames, its address space, in which drivers
/// map their registers, and the thread-stack region.
///
/// Made once, by ``Machine/adoptMemory(_:ram:)``, and owned by `kernelMain`, which lends it to the
/// drivers it brings up. Holding it is the right to add mappings to the kernel's live tables and to
/// take free frames. Every free frame is already mapped read-write at its own address, so a run's
/// bytes are usable at once (``memory(of:)``).
///
/// - Context: Thread context or early boot, one caller at a time. Never interrupt context.
@safe
public struct KernelMemory: ~Copyable, DeviceMemoryMapper {
    /// The end of the part of the kernel's region where RAM and devices are mapped at themselves.
    static var identityRegionEnd: PhysicalAddress { LiveTranslation.identityRegionEnd }

    /// The frames of the RAM the device tree describes, with those the kernel, its device tree
    /// window and the allocator's own bitmap use taken for good. New tables and thread stacks come
    /// from here too.
    private var frames: PageFrameAllocator

    /// Which slots of the thread-stack region hold a stack, and which have their pages mapped.
    private var threadStacks = ThreadStackRegion(layout: ThreadStackLayout(region: MemoryMap.threadStacks))

    /// The address space identifiers boxes hold.
    private var boxIdentifiers = AddressSpaceIdentifiers()

    /// How many page frames the RAM holds, free or not.
    public var pageCount: Int { frames.frameCount }

    /// How many page frames are free.
    public var freePageCount: Int { frames.freeFrameCount }

    /// How many thread stacks are handed out and not yet given back.
    public var threadStacksInUse: Int { threadStacks.slotsInUse }

    /// How many address space identifiers boxes hold.
    public var boxIdentifiersInUse: Int { boxIdentifiers.heldCount }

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

    /// A stack for a new thread: the lowest free slot of the thread-stack region. A slot used before
    /// comes with its pages still mapped; a new one takes four page frames and maps them read-write,
    /// never executable, above the slot's guard, with new tables from the frames.
    ///
    /// Only invalid entries and new tables are written, so no TLB entry goes stale and none is
    /// invalidated, as for every other mapping the kernel makes.
    ///
    /// - Throws: ``MemoryError/noFreeThreadStackSlot``, ``MemoryError/outOfPageFrames`` or
    ///   ``MemoryError/mapping(_:)``; no slot is taken then.
    public mutating func makeThreadStack() throws(MemoryError) -> ThreadStack {
        guard let slot = threadStacks.lowestFreeSlot() else {
            throw .noFreeThreadStackSlot
        }

        let addresses = threadStacks.layout.stack(ofSlot: slot)

        if !threadStacks.isMapped(slot) {
            try mapThreadStack(at: addresses.lowerBound)
        }

        threadStacks.take(slot)
        return ThreadStack(slot: slot, addresses: addresses)
    }

    /// Takes `stack`'s slot back. Its pages stay mapped, for the next thread to get as they are.
    public mutating func returnThreadStack(_ stack: consuming ThreadStack) {
        threadStacks.release(stack.slot)
    }

    /// An empty address space for a box, with `pageCount` new page frames for its tables and its
    /// memory, and an address space identifier of its own.
    ///
    /// - Throws: ``BoxError/noAddressSpaceIdentifier`` when all 255 are held;
    ///   ``BoxError/outOfFrames`` when no run of `pageCount` frames is free. Nothing is taken then.
    public mutating func makeBoxAddressSpace(pageCount: Int) throws(BoxError) -> BoxAddressSpace {
        guard let identifier = boxIdentifiers.take() else {
            throw .noAddressSpaceIdentifier
        }

        let run: PageFrameRun

        do {
            run = try frames.allocate(count: pageCount)
        } catch {
            boxIdentifiers.release(identifier)
            throw .outOfFrames
        }

        return BoxAddressSpace(frames: run, identifier: identifier)
    }

    /// Ends `space`: the CPU leaves its tree and forgets its TLB entries, then its frames and its
    /// identifier come back.
    ///
    /// - Important: Call it on the box's thread, after the box's last run.
    public mutating func endBoxAddressSpace(_ space: consuming BoxAddressSpace) {
        let identifier = space.identifier
        frames.free(space.end())
        boxIdentifiers.release(identifier)
    }

    #if EFI_TEST
        /// Exercise a low 16 MiB allocation before the heap. The host checks a loader sentinel
        /// beside the slots and independently compares the map with the reported free count.
        public mutating func exerciseBootFrames() -> Int {
            let count = 4096
            guard let run = try? takePages(count) else { preconditionFailure("no EFI test run") }

            // The mapping is writable and the entire run belongs to this call until returnPages.
            _ = unsafe memory(of: run).initializeMemory(as: UInt8.self, repeating: 0xa5)
            returnPages(run)
            return BootTablePool.used
        }
    #endif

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

    /// Maps a thread stack's worth of new page frames at `address` and up, for data.
    ///
    /// The frames stay the slot's for as long as the kernel runs, mapped or not: a mapping that fails
    /// half-way may have mapped some of them, and a frame mapped twice would let a thread's stack and
    /// whatever got the frame next write each other.
    private mutating func mapThreadStack(at address: VirtualAddress) throws(MemoryError) {
        let physical: Range<PhysicalAddress>

        do {
            physical = try frames.allocateForGood(count: ThreadStackLayout.stackPageCount)
        } catch {
            throw .outOfPageFrames
        }

        do {
            try LiveTranslation.map(physical, at: address, for: .data, tablesFrom: &frames)
        } catch {
            throw .mapping(error)
        }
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
