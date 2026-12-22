/// The page frames a box may use, handed to it whole when it is made, and taken from in order:
/// its translation tables, its program, its stack and later its heap.
///
/// One contiguous run, so the box's owner gives back one run when the box ends, whatever the box
/// used it for: nothing needs a list of frames. The budget is also the box's limit; a box that
/// asks for more than is left is refused, and nothing else in the kernel runs short.
public struct BoxFrameBudget: TableFrameSource {
    /// How many page frames a box gets, its tables included: 256 KiB.
    public static let pageCountPerBox = 64

    /// Every frame of the budget.
    public let frames: Range<PhysicalAddress>

    /// The first frame not yet taken.
    private var next: PhysicalAddress

    /// How many page frames are left.
    public var remainingPageCount: Int {
        Int((frames.upperBound.rawValue - next.rawValue) / PageGeometry.pageByteCount)
    }

    /// A budget of `frames`, which start and end on a page and are all untaken.
    public init(frames: Range<PhysicalAddress>) {
        precondition(
            PageGeometry.isPageAligned(frames.lowerBound.rawValue)
                && PageGeometry.isPageAligned(frames.upperBound.rawValue),
            "a budget is whole pages")
        self.frames = frames
        next = frames.lowerBound
    }

    /// The next `pageCount` frames, now taken; nil, and nothing taken, when fewer are left.
    public mutating func take(pageCount: Int) -> Range<PhysicalAddress>? {
        guard pageCount >= 0, pageCount <= remainingPageCount else {
            return nil
        }

        let start = next
        next = next.advanced(by: UInt64(pageCount) * PageGeometry.pageByteCount)
        return start..<next
    }

    /// A frame for a new translation table of the box, from the budget.
    public mutating func takeTableFrame() -> PhysicalAddress? {
        take(pageCount: 1)?.lowerBound
    }
}
