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

    /// Whether the kernel holds another amount of its heap than in `other`, and the same of all else.
    func differsOnlyInHeap(from other: KernelHoldings) -> Bool {
        heap != other.heap && freePageCount == other.freePageCount && bufferPagesInUse == other.bufferPagesInUse
            && threadStacksInUse == other.threadStacksInUse && openSlotCount == other.openSlotCount
    }
}
