import SwiftOS

/// Which of a large value's bytes a request is about. Whoever sends it may have put any numbers in.
public struct ByteRun: Equatable, Transferable, BitwiseCopyable {
    /// The first one.
    public let offset: UInt64

    /// How many.
    public let count: Int

    /// The `count` bytes from `offset` on.
    public init(at offset: UInt64, count: Int) {
        self.offset = offset
        self.count = count
    }
}
