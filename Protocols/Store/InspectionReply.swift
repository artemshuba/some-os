import StoreFormat
import SwiftOS

/// The answer to an ``InspectionRequest``.
public struct InspectionReply: Transferable, BitwiseCopyable {
    /// How it went.
    public let result: StoreResult

    /// What the scrub found, by the time it ended when the result is not ``StoreResult/done``.
    public let report: ScrubReport

    /// The answer that the scrub ended as `result` says, and found `report`.
    public init(_ result: StoreResult, _ report: ScrubReport) {
        self.result = result
        self.report = report
    }
}
