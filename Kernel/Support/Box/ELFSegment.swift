/// One segment of a program, as the loader maps it: where it goes in the box, which bytes of the
/// file fill its start, and what the box may do with its pages. The rest of its pages are zero.
public struct ELFSegment: Equatable, Sendable {
    /// The addresses the segment covers in the box: its start, a page boundary, to the end of its
    /// memory bytes.
    public let addresses: Range<VirtualAddress>

    /// The bytes of the file that fill the start of the segment; there may be none.
    public let fileBytes: Range<Int>

    /// What the box may do with its pages: run them, write them, or only read them.
    public let use: MemoryUse

    /// How many pages the segment takes.
    public var pageCount: Int {
        let byteCount = addresses.upperBound.rawValue - addresses.lowerBound.rawValue
        return Int((PageGeometry.roundUp(byteCount) ?? 0) / PageGeometry.pageByteCount)
    }

    public init(addresses: Range<VirtualAddress>, fileBytes: Range<Int>, use: MemoryUse) {
        self.addresses = addresses
        self.fileBytes = fileBytes
        self.use = use
    }
}
