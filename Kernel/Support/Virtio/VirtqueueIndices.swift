/// The driver's bookkeeping of a split virtqueue: which descriptors are free, which entry of the
/// available ring it fills next, and which entry of the used ring it reads next (virtio 1.3, 2.7).
///
/// Arithmetic only: the rings themselves are memory the device reads, and `SplitQueue` in `Drivers`
/// writes them by these numbers. A request is a chain of descriptors; the available ring names its
/// head, the device returns the head in the used ring, and the whole chain is free again then. The
/// ring of each index is as long as the descriptor table.
public struct VirtqueueIndices {
    /// The most descriptors a queue may have here: one bit of the free set for each.
    public static let maximumSize = UInt64.bitWidth

    /// How many descriptors the queue has, and how many entries each ring: a power of two.
    public let size: Int

    /// The free descriptors, bit `n` for descriptor `n`.
    private var free: UInt64

    /// For each descriptor that heads a chain the device was given, the chain's descriptors, bit
    /// `n` for descriptor `n`; zero for every other descriptor.
    private var chains: [UInt64]

    /// The available ring's `idx` after the entries offered so far: where the next one goes, modulo
    /// ``size``. It only increases, wrapping at 2^16 (virtio 1.3, 2.7.13.3).
    public private(set) var nextAvailable: UInt16 = 0

    /// The used ring's `idx` up to which the entries were read: where the next one is, modulo
    /// ``size``.
    public private(set) var nextUsed: UInt16 = 0

    /// How many descriptors are free.
    public var freeCount: Int {
        free.nonzeroBitCount
    }

    /// The bookkeeping of a queue of `size` descriptors, all free and nothing offered; nil unless
    /// `size` is a power of two of at most ``maximumSize``.
    public init?(size: Int) {
        guard size >= 1, size <= Self.maximumSize, size & (size - 1) == 0 else {
            return nil
        }

        self.size = size
        free = Self.allFree(size)
        chains = Array(repeating: 0, count: size)
    }

    /// The size of a queue whose device takes at most `deviceMaximum` descriptors: the largest
    /// power of two no larger than it or ``maximumSize``; nil when the device takes none, so the
    /// queue is not there (virtio 1.3, 4.2.2, `QueueSizeMax`).
    public static func size(forDeviceMaximum deviceMaximum: UInt32) -> Int? {
        guard deviceMaximum >= 1 else {
            return nil
        }

        let bounded = min(Int(deviceMaximum), maximumSize)
        return 1 << (Int.bitWidth - 1 - bounded.leadingZeroBitCount)
    }

    /// Takes `length` free descriptors for one chain, lowest first, and returns them in that order:
    /// the first is the chain's head. Nil when fewer are free; then nothing is taken.
    public mutating func takeChain(length: Int) -> [UInt16]? {
        precondition(length >= 1, "a chain has at least one descriptor")

        guard free.nonzeroBitCount >= length else {
            return nil
        }

        var descriptors: [UInt16] = []
        var chain: UInt64 = 0

        for _ in 0..<length {
            let descriptor = free.trailingZeroBitCount
            let bit: UInt64 = 1 << UInt64(descriptor)
            free &= ~bit
            chain |= bit
            descriptors.append(UInt16(descriptor))
        }

        chains[Int(descriptors[0])] = chain
        return descriptors
    }

    /// Frees the chain `head` heads, which the device has returned. Traps when `head` heads no
    /// chain the device holds: a device that returns what it was not given is not trusted further.
    public mutating func giveBackChain(_ head: UInt16) {
        precondition(Int(head) < size, "a device returned a descriptor it was not given")
        let chain = chains[Int(head)]
        precondition(chain != 0, "a device returned a descriptor it was not given")
        free |= chain
        chains[Int(head)] = 0
    }

    /// The entry of the available ring the next offer fills; counts it offered, so ``nextAvailable``
    /// is then the `idx` to publish.
    public mutating func offer() -> Int {
        let entry = Int(nextAvailable) & (size - 1)
        nextAvailable &+= 1
        return entry
    }

    /// Whether the device has used entries not read yet, when its used ring's `idx` is
    /// `deviceIndex`.
    public func hasUsed(deviceIndex: UInt16) -> Bool {
        deviceIndex != nextUsed
    }

    /// The entry of the used ring to read next; counts it read.
    public mutating func takeUsed() -> Int {
        let entry = Int(nextUsed) & (size - 1)
        nextUsed &+= 1
        return entry
    }

    /// Starts again from nothing offered, every descriptor free: after the device was reset.
    public mutating func restart() {
        free = Self.allFree(size)
        for index in chains.indices { chains[index] = 0 }
        nextAvailable = 0
        nextUsed = 0
    }

    /// A free set with the low `size` bits set.
    private static func allFree(_ size: Int) -> UInt64 {
        size == maximumSize ? .max : (1 << UInt64(size)) - 1
    }
}
