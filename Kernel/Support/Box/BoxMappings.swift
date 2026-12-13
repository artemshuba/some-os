/// What each mapped stretch of a box's addresses is backed by: page frames, and what the box may do
/// there.
///
/// The kernel reads and writes a box's memory through this record, by page frame at the frame's
/// own address, never through the box's addresses: whichever box's tables are active, and whatever
/// the box did since, the answer comes from what the kernel itself mapped.
///
/// - Context: Thread, one caller at a time. Recording allocates, as arrays do.
public struct BoxMappings {
    /// What the kernel does with a stretch of the box's memory for it.
    public enum Access: Sendable {
        /// Reads it, as a box hands over bytes to write: any box mapping allows it.
        case read

        /// Writes it, as a box hands over a buffer to fill: only box data allows it.
        case write
    }

    /// One mapped stretch: whole pages, backed by consecutive frames.
    private struct Stretch {
        /// The box's addresses.
        let pages: Range<VirtualAddress>

        /// The frame behind the first page.
        let firstFrame: PhysicalAddress

        let use: MemoryUse
    }

    /// The stretches, in the order they were recorded; they never overlap.
    private var stretches: [Stretch] = []

    /// Nothing mapped.
    public init() {}

    /// Records that `frames` are mapped at `address` and up for `use`, one of the box uses.
    ///
    /// - Important: Traps for a kernel use, a stretch that is not whole pages, or one that overlaps a
    ///   recorded stretch: the box's own mapping code is wrong then, not its input.
    public mutating func record(_ frames: Range<PhysicalAddress>, at address: VirtualAddress, for use: MemoryUse) {
        precondition(use == .boxCode || use == .boxConstants || use == .boxData, "a box mapping has a box use")
        precondition(
            PageGeometry.isPageAligned(address.rawValue) && PageGeometry.isPageAligned(frames.lowerBound.rawValue)
                && PageGeometry.isPageAligned(frames.upperBound.rawValue),
            "a box mapping is whole pages")

        let pages = address..<address.advanced(by: frames.upperBound.rawValue - frames.lowerBound.rawValue)
        precondition(!stretches.contains { $0.pages.overlaps(pages) }, "box mappings never overlap")
        stretches.append(Stretch(pages: pages, firstFrame: frames.lowerBound, use: use))
    }

    /// The frames behind `range`, in order, one stretch of physical memory per mapped stretch it
    /// crosses; nil when any of its bytes is not mapped, or not mapped for `access`. An empty range
    /// is backed by nothing.
    public func backing(of range: Range<VirtualAddress>, for access: Access) -> [Range<PhysicalAddress>]? {
        var backing: [Range<PhysicalAddress>] = []
        var cursor = range.lowerBound

        while cursor < range.upperBound {
            guard let stretch = stretches.first(where: { $0.pages.contains(cursor) }), allows(stretch.use, access)
            else {
                return nil
            }

            let end = min(stretch.pages.upperBound, range.upperBound)
            let start = stretch.firstFrame.advanced(by: cursor.rawValue - stretch.pages.lowerBound.rawValue)
            backing.append(start..<start.advanced(by: end.rawValue - cursor.rawValue))
            cursor = end
        }

        return backing
    }

    /// Whether a stretch mapped for `use` may be used for `access`.
    private func allows(_ use: MemoryUse, _ access: Access) -> Bool {
        switch access {
        case .read: true
        case .write: use == .boxData
        }
    }
}
