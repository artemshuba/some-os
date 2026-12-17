import Support
import Synchronization
import _Volatile

/// A split virtqueue whose three parts share one page of RAM (virtio 1.3, 2.7): the descriptor
/// table, the available ring the driver writes and the used ring the device writes.
///
/// Each request is a chain of descriptors, each over contiguous bytes of a buffer. The kernel alone
/// writes the descriptors, so every address the device is given comes from the kernel's own record
/// of a buffer.
/// The parts are at fixed offsets, each aligned past what the standard asks for: the table at the
/// start (16 bytes), the available ring at 1 KiB (2 bytes) and the used ring at 2 KiB (4 bytes).
/// With at most ``VirtqueueIndices/maximumSize`` descriptors, each part fits before the next. The
/// last KiB holds 64 memory entries of 16 bytes, one at each descriptor's index, for a descriptor
/// that gives one (``DescriptorContent/memoryEntry(naming:byteCount:)``): the device reads it as
/// long as the descriptor is its.
///
/// - Context: Thread. The kernel serializes its callers.
public struct SplitQueue {
    /// The bytes the queue's parts take: one page.
    public static let ringsByteCount = 4096

    /// The size of a descriptor: `addr` (64 bits), `len` (32), `flags` (16), `next` (16).
    private static let descriptorByteCount: UInt = 16

    /// Where a descriptor's `len` is in it.
    private static let lengthOffset: UInt = 8

    /// Where a descriptor's `flags` are in it.
    private static let flagsOffset: UInt = 12

    /// Where a descriptor's `next` is in it.
    private static let nextOffset: UInt = 14

    /// `VIRTQ_DESC_F_NEXT`: the chain goes on at the descriptor `next` names (virtio 1.3, 2.7.5).
    private static let nextFlag: UInt16 = 1

    /// `VIRTQ_DESC_F_WRITE`: the device writes the buffer, rather than reads it (virtio 1.3, 2.7.5).
    private static let deviceWritesFlag: UInt16 = 2

    /// Where the available ring starts in the page.
    private static let availableRingOffset: UInt = 1024

    /// Where the used ring starts in the page.
    private static let usedRingOffset: UInt = 2048

    /// Where a ring's `idx` is in it, after its 16-bit `flags`.
    private static let ringIndexOffset: UInt = 2

    /// Where a ring's entries start in it, after `flags` and `idx`.
    private static let ringEntriesOffset: UInt = 4

    /// The size of an available ring's entry: a descriptor's index.
    private static let availableEntryByteCount: UInt = 2

    /// The size of a used ring's entry: `id` (32 bits), then `len` (32).
    private static let usedEntryByteCount: UInt = 8

    /// Where a used entry's `len` is in it.
    private static let usedLengthOffset: UInt = 4

    /// The size of the stores that clear the page.
    private static let clearingStoreByteCount: UInt = 8

    /// Where the memory entries start in the page: one for each descriptor, at its index.
    private static let memoryEntriesOffset: UInt = 3072

    /// The size of a memory entry (``DescriptorContent/memoryEntryByteCount``).
    private static let memoryEntryByteCount = UInt(DescriptorContent.memoryEntryByteCount)

    /// Where a memory entry's `length` is in it.
    private static let memoryEntryLengthOffset: UInt = 8

    /// Where a memory entry's `padding` is in it.
    private static let memoryEntryPaddingOffset: UInt = 12

    /// Where the page starts: RAM, mapped at its own address, which is also the address the device
    /// reaches it at.
    public let base: UInt

    /// Which descriptors are free, and how far each ring got.
    private var indices: VirtqueueIndices

    /// How many descriptors the queue has.
    public var size: Int {
        indices.size
    }

    /// The physical address of the descriptor table, `QueueDesc`.
    var descriptorArea: UInt64 {
        UInt64(base)
    }

    /// The physical address of the available ring, `QueueDriver`.
    var driverArea: UInt64 {
        UInt64(base + Self.availableRingOffset)
    }

    /// The physical address of the used ring, `QueueDevice`.
    var deviceArea: UInt64 {
        UInt64(base + Self.usedRingOffset)
    }

    /// The queue over the page at `base`, as large as a device that takes at most `deviceMaximum`
    /// descriptors allows, nothing offered: nil when the device takes none.
    ///
    /// - Important: Whoever calls this vouches that the page at `base` is the queue's alone, RAM
    ///   mapped at its own address, until the device was reset for the last time: the queue writes
    ///   it, and the device does.
    init?(ringsAt base: UInt, deviceMaximum: UInt32) {
        guard let size = VirtqueueIndices.size(forDeviceMaximum: deviceMaximum),
            let indices = VirtqueueIndices(size: size)
        else {
            return nil
        }

        precondition(base % UInt(Self.ringsByteCount) == 0, "a queue's rings start on a page")
        self.base = base
        self.indices = indices
    }

    /// Gives the device one request, `contents` in that order, a descriptor each, chained; returns
    /// the chain's head, which the device returns when it is done, or nil when too few descriptors
    /// are free. The device sees the request once it is told (``VirtioTransport/notify()``).
    ///
    /// Follows virtio 1.3, 2.7.13: the descriptors and the ring's entry are written, then a barrier,
    /// then the ring's `idx`, then a barrier before the notification.
    public mutating func offer(_ contents: [DescriptorContent]) -> UInt16? {
        guard let descriptors = indices.takeChain(length: contents.count) else {
            return nil
        }

        for (position, content) in contents.enumerated() {
            let next = position + 1 < descriptors.count ? descriptors[position + 1] : nil
            write(content, into: descriptors[position], continuingAt: next)
        }

        let head = descriptors[0]
        let slot = UInt(indices.offer())
        store(head, at: Self.availableRingOffset + Self.ringEntriesOffset + slot * Self.availableEntryByteCount)
        Self.orderForDevice()
        store(indices.nextAvailable, at: Self.availableRingOffset + Self.ringIndexOffset)
        Self.orderForDevice()
        return head
    }

    /// Takes the next request the device has used: its chain's head and how many bytes the device
    /// wrote into it; nil when it has used none since the last call (virtio 1.3, 2.7.14). The
    /// chain's descriptors are free again.
    ///
    /// - Important: Traps when the device returns a descriptor the queue did not give it.
    public mutating func takeUsed() -> (descriptor: UInt16, writtenByteCount: UInt32)? {
        let deviceIndex: UInt16 = load(at: Self.usedRingOffset + Self.ringIndexOffset)

        guard indices.hasUsed(deviceIndex: deviceIndex) else {
            return nil
        }

        // The entry is read after the index that published it.
        Self.orderForDevice()
        let entry = Self.usedRingOffset + Self.ringEntriesOffset + UInt(indices.takeUsed()) * Self.usedEntryByteCount
        let id: UInt32 = load(at: entry)
        let written: UInt32 = load(at: entry + Self.usedLengthOffset)

        precondition(id < UInt32(indices.size), "a device returned a descriptor it was not given")
        indices.giveBackChain(UInt16(id))
        return (UInt16(id), written)
    }

    /// Clears the page and starts again with every descriptor free and nothing offered, as the
    /// standard asks of a new queue (virtio 1.3, 4.2.3.2, step 4). Only before setting QueueReady.
    mutating func restart() {
        for offset in stride(from: 0, to: UInt(Self.ringsByteCount), by: Int(Self.clearingStoreByteCount)) {
            store(UInt64(0), at: offset)
        }

        indices.restart()
    }

    /// A barrier between the CPU's accesses to the rings and the device's: `DMB ISH`, which orders
    /// every access before it against every access after it for the inner shareable domain. QEMU's
    /// device models run on the host's cores, which observe that domain.
    private static func orderForDevice() {
        atomicMemoryFence(ordering: .sequentiallyConsistent)
    }

    /// Writes `content` into `descriptor`, linked to `next` when the chain goes on. A memory entry
    /// goes into the descriptor's own place in the page, which the descriptor then gives.
    private func write(_ content: DescriptorContent, into descriptor: UInt16, continuingAt next: UInt16?) {
        let entry = UInt(descriptor) * Self.descriptorByteCount
        let access = content.deviceWrites ? Self.deviceWritesFlag : 0

        if content.isMemoryEntry {
            let memoryEntry = Self.memoryEntriesOffset + UInt(descriptor) * Self.memoryEntryByteCount
            store(content.address, at: memoryEntry)
            store(content.byteCount, at: memoryEntry + Self.memoryEntryLengthOffset)
            store(UInt32(0), at: memoryEntry + Self.memoryEntryPaddingOffset)
            store(UInt64(base + memoryEntry), at: entry)
            store(UInt32(Self.memoryEntryByteCount), at: entry + Self.lengthOffset)
        } else {
            store(content.address, at: entry)
            store(content.byteCount, at: entry + Self.lengthOffset)
        }

        store(next == nil ? access : access | Self.nextFlag, at: entry + Self.flagsOffset)
        store(next ?? 0, at: entry + Self.nextOffset)
    }

    /// Writes the 64-bit field at `offset` in the page once, little-endian as the CPU is; the
    /// compiler neither drops nor merges the access.
    private func store(_ value: UInt64, at offset: UInt) {
        // Valid because the page is the queue's (see `init`) and the offsets are the fixed ones
        // above, inside the page and aligned to the field's size.
        unsafe VolatileMappedRegister<UInt64>(unsafeBitPattern: base + offset).store(value)
    }

    /// Writes the 32-bit field at `offset` in the page once.
    private func store(_ value: UInt32, at offset: UInt) {
        // Valid for the same reason as `store(_:at:)` of a 64-bit field.
        unsafe VolatileMappedRegister<UInt32>(unsafeBitPattern: base + offset).store(value)
    }

    /// Writes the 16-bit field at `offset` in the page once.
    private func store(_ value: UInt16, at offset: UInt) {
        // Valid for the same reason as `store(_:at:)` of a 64-bit field.
        unsafe VolatileMappedRegister<UInt16>(unsafeBitPattern: base + offset).store(value)
    }

    /// Reads the 32-bit field at `offset` in the page once.
    private func load(at offset: UInt) -> UInt32 {
        // Valid for the same reason as `store(_:at:)` of a 64-bit field.
        unsafe VolatileMappedRegister<UInt32>(unsafeBitPattern: base + offset).load()
    }

    /// Reads the 16-bit field at `offset` in the page once.
    private func load(at offset: UInt) -> UInt16 {
        // Valid for the same reason as `store(_:at:)` of a 64-bit field.
        unsafe VolatileMappedRegister<UInt16>(unsafeBitPattern: base + offset).load()
    }
}
