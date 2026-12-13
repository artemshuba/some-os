import Support

/// A stack for one kernel thread: four pages of RAM mapped read-write at a slot of the
/// thread-stack region, above the slot's unmapped guard.
///
/// Made by ``KernelMemory/makeThreadStack()`` and given back with
/// ``KernelMemory/returnThreadStack(_:)``, which keeps the slot's pages mapped for the next thread.
/// Noncopyable: one thread runs on it, and it is given back once.
///
/// - Context: Any. Holds values only.
public struct ThreadStack: ~Copyable {
    /// The slot of the thread-stack region it fills.
    let slot: Int

    /// Its addresses. It grows down from the upper bound.
    public let addresses: Range<VirtualAddress>
}
