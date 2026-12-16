/// A large value that a transaction changed and nothing stands for yet: the commit writes the object that
/// does.
public struct LargeDraft: Equatable, Sendable {
    /// The value as it is now.
    public let value: LargeValue

    /// How many blocks its pieces took that were written so far, the ones written over among them.
    private let writtenBlockCount: Int

    /// How many blocks of pieces writing it once more takes at most: no more than were written, nor than it
    /// has.
    var storedBlockCount: Int {
        let blockCount = value.chunkCount.multipliedReportingOverflow(
            by: UInt64(StoreGeometry.maximumObjectBlockCount))
        return blockCount.overflow ? writtenBlockCount : min(writtenBlockCount, Int(clamping: blockCount.partialValue))
    }

    /// A draft that is `value` yet.
    public init(of value: LargeValue) {
        self.init(value, writtenBlockCount: 0)
    }

    /// The draft `value`, whose pieces took `writtenBlockCount` blocks.
    private init(_ value: LargeValue, writtenBlockCount: Int) {
        self.value = value
        self.writtenBlockCount = writtenBlockCount
    }

    /// The draft once it is `value`, for which pieces of `blockCount` blocks were written.
    func changed(to value: LargeValue, writing blockCount: Int) -> LargeDraft {
        LargeDraft(value, writtenBlockCount: writtenBlockCount + blockCount)
    }
}
