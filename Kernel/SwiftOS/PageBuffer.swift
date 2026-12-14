/// Pages of memory, zeroed when taken, that one domain holds at a time: what a disk, a network or a
/// screen moves.
///
/// A capability: only the kernel makes one, from a ``PageAllowance``, and it cannot be copied; it
/// may be sent, which moves it, and its pages stay where they are, never copied. Dropping it closes
/// it, and its pages go back to the kernel and to the allowance it came from.
///
/// Its bytes are reached through a span that lives only inside a closure (``withBytes(_:)``,
/// ``withMutableBytes(_:)``), so no reference to them survives the buffer's move.
///
/// Frozen, so that giving it up to a virtio request can end it without closing its slot, which the
/// request holds from then on (``chainEntry()``).
@frozen
public struct PageBuffer: ~Copyable, Transferable {
    /// The size of a page, in bytes: a buffer is a whole number of them.
    public static let pageByteCount = 4096

    /// The size of the buffer in bytes: a whole number of pages.
    public let byteCount: Int

    /// The kernel's slot this capability names.
    package let slot: SlotName

    /// Where the bytes start: the pages are a run of page frames, mapped at their own addresses.
    private let base: UInt

    /// The capability for `slot`, over the `byteCount` bytes at `base`. Only the kernel makes one,
    /// for a run of page frames it took for this buffer alone.
    package init(slot: SlotName, base: UInt, byteCount: Int) {
        self.slot = slot
        self.base = base
        self.byteCount = byteCount
    }

    /// The capability for the buffer of `entry`, which a device returned. Only the kernel's answer
    /// makes one.
    package init(_ entry: ChainEntry) {
        self.init(slot: entry.slot, base: entry.base, byteCount: entry.byteCount)
    }

    deinit {
        KernelLink.services.close(slot)
    }

    /// A buffer carries its own capability.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { buffer, visit in visit(buffer.slot) }
    }

    /// Gives the buffer up to a virtio request: the request holds its slot from here on, and the
    /// buffer is gone without closing it.
    package consuming func chainEntry() -> ChainEntry {
        let entry = ChainEntry(slot: slot, base: base, byteCount: byteCount)
        discard self
        return entry
    }

    /// Calls `body` with the buffer's bytes to read, and returns what it returns.
    public func withBytes<Result: ~Copyable, Failure: Error>(
        _ body: (Span<UInt8>) throws(Failure) -> Result
    ) throws(Failure) -> Result {
        // Valid because the buffer's pages are the kernel's mapped RAM at `base`, held for this
        // buffer while it lives, and the span ends with the closure, before the buffer can move.
        let start = unsafe UnsafePointer<UInt8>(bitPattern: base)

        guard let start = unsafe start else {
            preconditionFailure("a page buffer starts at address zero")
        }

        return try body(unsafe Span(_unsafeStart: start, count: byteCount))
    }

    /// Calls `body` with the buffer's bytes to read and write, and returns what it returns.
    public mutating func withMutableBytes<Result: ~Copyable, Failure: Error>(
        _ body: (inout MutableSpan<UInt8>) throws(Failure) -> Result
    ) throws(Failure) -> Result {
        // Valid for the same reason as in `withBytes(_:)`; `mutating` makes this the one access.
        let start = unsafe UnsafeMutablePointer<UInt8>(bitPattern: base)

        guard let start = unsafe start else {
            preconditionFailure("a page buffer starts at address zero")
        }

        var bytes = unsafe MutableSpan(_unsafeStart: start, count: byteCount)
        return try body(&bytes)
    }
}
