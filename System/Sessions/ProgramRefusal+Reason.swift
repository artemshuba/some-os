import ProgramLibrary

extension ProgramRefusal {
    /// Why a program did not start, as the user reads it after the program's name.
    var reason: StaticString {
        switch self {
        case .noSuchProgram: "not started: not installed"
        case .incomplete: "not started: image is incomplete"
        case .tooLarge: "not started: image is too large"
        case .noMemory: "not started: no memory for the image"
        case .noStore: "not started: the data disk cannot be read"
        }
    }
}
