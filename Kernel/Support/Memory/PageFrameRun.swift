/// A run of contiguous page frames, and the duty to give them back.
///
/// Made only by a ``PageFrameAllocator``. Copying it does not compile, so no two owners hold the
/// same frames, and giving it back consumes it, so it cannot be freed twice. Dropping it traps:
/// a run must go back to its allocator, or be handed on to something that keeps it for good.
///
/// - Context: Any; it holds values only.
@frozen
public struct PageFrameRun: ~Copyable {
    /// The first frame's address, on a page.
    public let first: PhysicalAddress

    /// How many frames the run holds, at least one.
    public let count: Int

    /// The bytes the run covers.
    public var addresses: Range<PhysicalAddress> {
        first..<first.advanced(by: UInt64(count) << PageGeometry.pageShift)
    }

    init(first: PhysicalAddress, count: Int) {
        self.first = first
        self.count = count
    }

    deinit {
        preconditionFailure("a run of page frames was dropped instead of given back")
    }

    /// Gives up the duty to return the frames and says which they were. For the allocator's own
    /// `free`, and for frames that are kept for good, such as translation tables.
    consuming func relinquish() -> Range<PhysicalAddress> {
        let addresses = addresses
        discard self
        return addresses
    }
}
