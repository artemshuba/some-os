/// A stretch of another byte source, read through it: the file bytes of one segment of a program.
public struct ByteSlice<Base: ByteSource>: ByteSource {
    /// The bytes the slice reads.
    private let base: Base

    /// Where the slice lies in `base`.
    private let offsets: Range<Int>

    public var byteCount: Int { offsets.count }

    /// The bytes of `base` at `offsets`.
    ///
    /// - Important: Traps when `offsets` is not inside `0..<base.byteCount`.
    public init(of base: Base, at offsets: Range<Int>) {
        precondition(offsets.lowerBound >= 0 && offsets.upperBound <= base.byteCount, "a slice inside its bytes")
        self.base = base
        self.offsets = offsets
    }

    public func byte(at offset: Int) -> UInt8 {
        precondition(offset >= 0 && offset < byteCount, "an offset inside the slice")
        return base.byte(at: offsets.lowerBound + offset)
    }
}
