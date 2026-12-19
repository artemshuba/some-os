import ShellSession

extension ShellResult {
    /// Whether the user needs no word about a program that ended so: it did its work, or they stopped it.
    var isExpected: Bool {
        switch self {
        case .exited(status: 0), .cancelled: true
        default: false
        }
    }

    /// What the interpreter is told of a program that ended so. The reason, a fault's address among them,
    /// stays with the session, which shows it on the console.
    init(_ ending: DomainEnd) {
        switch ending {
        case .exited(let status): self = .exited(status: status)
        case .stopped: self = .cancelled
        case .threadUnavailable: self = .noThread
        case .notStarted: self = .notStarted

        // The last two are a typed domain's, which no command is.
        case .faulted, .faultedInCode, .finished: self = .faulted
        }
    }
}
