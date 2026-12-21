import StoreFormat

/// Why the storage domain opened no store on the blocks it was given. It wrote nothing to them, or only
/// what makes a new store where the disk's maker had marked one.
enum StorageRefusal: Error {
    /// The disk domain did not say what its disk is.
    case noDisk

    /// The disk takes no writes.
    case readOnly

    /// The disk takes writes, and has no way to make them durable.
    case forgetful

    /// There is no store this domain may open or make.
    case store(StoreFailure)

    /// What the refusal says of the disk, for the kernel.
    var finding: StorageFinding {
        switch self {
        case .store(.notProvisioned): .nothing
        case .noDisk, .readOnly, .forgetful, .store: .unusable
        }
    }

    /// The reason, for the domain's line.
    var reason: String {
        switch self {
        case .noDisk: "its disk did not answer"
        case .readOnly: "the disk is read-only"
        case .forgetful: "the disk has no way to make a write durable"
        case .store(let failure): Self.reason(of: failure)
        }
    }

    /// Why the store's format gave up with `failure`.
    private static func reason(of failure: StoreFailure) -> String {
        switch failure {
        case .notKept: "the disk does not keep what it is given"
        case .damaged(let block): "block \(block) is damaged, and is left as it is"
        case .unsupportedFormat: "its format is not one this domain knows, and is left as it is"
        case .notProvisioned: "it holds no store and is not marked as new, and is left as it is"
        case .otherExtent(let count): "its store was made for \(count) blocks, and is left as it is"
        case .tooSmall: "it was given too few blocks"
        case .medium, .full, .outOfRange, .absent, .noSuchRevision, .otherPolicy, .refused, .ended:
            "the disk did not read or write its blocks"
        }
    }
}
