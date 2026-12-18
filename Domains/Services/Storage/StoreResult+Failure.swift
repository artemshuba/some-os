import Store
import StoreFormat

/// What a store's failure is to a client.
extension StoreResult {
    /// The answer to a request the store did not do because of `failure`.
    init(_ failure: StoreFailure) {
        switch failure {
        case .full:
            self = .full
        case .absent:
            self = .notReached
        case .noSuchRevision:
            self = .noSuchRevision
        case .outOfRange:
            self = .outOfRange
        case .damaged:
            self = .damaged
        case .refused(.tooLarge), .refused(.tooManyLinks):
            self = .tooMany
        case .refused, .otherPolicy:
            self = .refused
        case .medium, .notKept, .tooSmall, .unsupportedFormat, .notProvisioned, .otherExtent, .ended:
            self = .unavailable
        }
    }
}
