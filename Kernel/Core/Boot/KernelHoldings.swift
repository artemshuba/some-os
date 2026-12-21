import Support

/// What the kernel holds that a typed domain takes a share of and must give back: taken before and
/// after some domains, the two are equal when they left nothing behind.
///
/// - Context: Thread.
struct KernelHoldings: Equatable {
    /// The page frames free for anyone to take.
    let freePageCount: Int

    /// The page frames page buffers hold.
    let bufferPagesInUse: Int

    /// The kernel heap's size and use.
    let heap: HeapStatistics

    /// The thread stacks handed out.
    let threadStacksInUse: Int

    /// The open slots, of every holder.
    let openSlotCount: Int

    /// What the kernel holds now.
    static var now: KernelHoldings {
        KernelHoldings(
            freePageCount: KernelHeap.freePageCount, bufferPagesInUse: KernelHeap.bufferPagesInUse,
            heap: KernelHeap.statistics, threadStacksInUse: KernelHeap.threadStacksInUse,
            openSlotCount: DomainRegistry.openSlotCount)
    }

    /// Whether the kernel holds what it held in `other`, its heap's use aside, which may differ by less than
    /// one block: the heap counts a free tail too short to split as part of the block before it, so the same
    /// objects in other places can take a few bytes more or less. Anything left behind takes a block at least.
    func holdsTheSame(as other: KernelHoldings) -> Bool {
        let heapUseChange = heap.bytesInUse - other.heap.bytesInUse

        return freePageCount == other.freePageCount && bufferPagesInUse == other.bufferPagesInUse
            && threadStacksInUse == other.threadStacksInUse && openSlotCount == other.openSlotCount
            && heap.regionCount == other.heap.regionCount && heap.byteCount == other.heap.byteCount
            && abs(heapUseChange) < BlockHeap.minimumBlockBytes
    }

    /// Whether the kernel holds another amount of its heap than in `other`, and the same of all else.
    func differsOnlyInHeap(from other: KernelHoldings) -> Bool {
        heap != other.heap && freePageCount == other.freePageCount && bufferPagesInUse == other.bufferPagesInUse
            && threadStacksInUse == other.threadStacksInUse && openSlotCount == other.openSlotCount
    }
}
