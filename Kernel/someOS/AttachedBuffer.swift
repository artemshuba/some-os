/// A page buffer a virtio device keeps reading after the request that named it: a GPU's backing,
/// which it reads at every transfer (virtio 1.3, 5.7.6.1). ``VirtioDevice/attach(_:)`` makes one.
///
/// A capability: it cannot be copied, and the domain draws into it as into a ``PageBuffer``. A
/// request names its pages only through the kernel: ``VirtioChain/deviceReadsMemoryEntries(of:)``
/// has the kernel write the memory entries, so the domain never writes an address the device reads.
/// Dropping it closes it, but its pages go back only once its device was reset: until then the
/// device may still read them.
public struct AttachedBuffer: ~Copyable, Transferable {
    /// How many memory entries name the buffer's pages: one, as they are one run of page frames. A
    /// command that attaches it says this many.
    public static let memoryEntryCount = 1

    /// The buffer whose slot the kernel records as attached.
    private var buffer: PageBuffer

    /// The size of the buffer in bytes: a whole number of pages.
    public var byteCount: Int {
        buffer.byteCount
    }

    /// The kernel's slot this capability names, the buffer's.
    package var slot: SlotName {
        buffer.slot
    }

    /// The attached form of `buffer`, whose slot the kernel recorded as attached to a device. Only
    /// ``VirtioDevice/attach(_:)`` makes one.
    package init(_ buffer: consuming PageBuffer) {
        self.buffer = buffer
    }

    /// An attached buffer carries its buffer's capability.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { attached, visit in PageBuffer.transferWitness.visitSlots(attached.buffer, visit) }
    }

    /// Calls `body` with the buffer's bytes to read, and returns what it returns.
    public func withBytes<Result: ~Copyable, Failure: Error>(
        _ body: (Span<UInt8>) throws(Failure) -> Result
    ) throws(Failure) -> Result {
        try buffer.withBytes(body)
    }

    /// Calls `body` with the buffer's bytes to read and write, and returns what it returns. The
    /// device may read them meanwhile, as a screen shows what is being drawn.
    public mutating func withMutableBytes<Result: ~Copyable, Failure: Error>(
        _ body: (inout MutableSpan<UInt8>) throws(Failure) -> Result
    ) throws(Failure) -> Result {
        try buffer.withMutableBytes(body)
    }
}
