/// Why a core did not start: the core is outside the cores the kernel takes, or the firmware's
/// `CPU_ON` refused it (Arm DEN 0022F.b, 5.6.2, with the codes of 5.2.2).
public enum CoreStartError: Error, Equatable {
    /// The core's affinity names a core outside ``Support/CoreIndex/limit``, or above the first
    /// affinity level, which the kernel does not number.
    case outsideCoreLimit

    /// No conduit to the firmware is known, so no call was made.
    case noFirmware

    /// `INVALID_PARAMETERS`: the firmware knows no core of that affinity.
    case invalidParameters

    /// `INVALID_ADDRESS`: the firmware refuses the entry point's address.
    case invalidAddress

    /// `ALREADY_ON`: the core is running already.
    case alreadyOn

    /// `ON_PENDING`: an earlier `CPU_ON` for the core has not finished.
    case onPending

    /// `INTERNAL_FAILURE`: the core cannot be powered up.
    case internalFailure

    /// `DENIED`: the firmware keeps the core from the kernel.
    case denied

    /// Any other value, which `CPU_ON` is not documented to return.
    case unexpectedResult

    /// The reason a panic prints.
    public var reason: StaticString {
        switch self {
        case .outsideCoreLimit:
            "a core's affinity is outside the cores the kernel numbers"
        case .noFirmware:
            "no firmware conduit to start a core through"
        case .invalidParameters:
            "the firmware knows no core of that affinity"
        case .invalidAddress:
            "the firmware refused the entry point of a core"
        case .alreadyOn:
            "a core to start was already on"
        case .onPending:
            "a core to start was already being started"
        case .internalFailure:
            "the firmware could not power a core up"
        case .denied:
            "the firmware denied a core to the kernel"
        case .unexpectedResult:
            "the firmware answered a core's start with an undocumented value"
        }
    }

    /// The error for `CPU_ON`'s result `value`, or nil for `SUCCESS`, 0 (Arm DEN 0022F.b, 5.2.2).
    init?(result value: Int64) {
        switch value {
        case 0: return nil
        case -2: self = .invalidParameters
        case -3: self = .denied
        case -4: self = .alreadyOn
        case -5: self = .onPending
        case -6: self = .internalFailure
        case -9: self = .invalidAddress
        default: self = .unexpectedResult
        }
    }
}
