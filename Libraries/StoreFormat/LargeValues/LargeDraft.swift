/// A large value that a transaction changed and nothing stands for yet: the commit writes the object that
/// does.
public struct LargeDraft: Equatable, Sendable {
    /// The value as it is now.
    public let value: LargeValue

    /// How many blocks were written for it so far: its pieces and the lists of them, the ones written over among
    /// them.
    private let writtenBlockCount: Int

    /// The most of those that one piece took, with the nodes of the list that were made anew for it.
    private let pieceBlockCount: Int

    /// How many blocks writing it once more takes at most, a piece after the other: no more than were written, nor
    /// than so many pieces take. The lists count, since each write makes its part of the list anew and only making
    /// room frees the one before.
    var storedBlockCount: Int {
        let blockCount = value.chunkCount.multipliedReportingOverflow(by: UInt64(pieceBlockCount))
        return blockCount.overflow ? writtenBlockCount : min(writtenBlockCount, Int(clamping: blockCount.partialValue))
    }

    /// A draft that is `value` yet.
    public init(of value: LargeValue) {
        self.init(value, writtenBlockCount: 0, pieceBlockCount: 0)
    }

    /// The draft `value`, for which `writtenBlockCount` blocks were written, `pieceBlockCount` at most for a piece.
    private init(_ value: LargeValue, writtenBlockCount: Int, pieceBlockCount: Int) {
        self.value = value
        self.writtenBlockCount = writtenBlockCount
        self.pieceBlockCount = pieceBlockCount
    }

    /// The draft once it is `value`, for which `blockCount` blocks were written with `pieceCount` pieces.
    ///
    /// - Precondition: `pieceCount` is not 0 when `blockCount` is not.
    func changed(to value: LargeValue, writing blockCount: Int, forPieces pieceCount: Int) -> LargeDraft {
        let mean = pieceCount > 0 ? (blockCount + pieceCount - 1) / pieceCount : 0
        return LargeDraft(
            value, writtenBlockCount: writtenBlockCount + blockCount, pieceBlockCount: max(pieceBlockCount, mean))
    }
}
