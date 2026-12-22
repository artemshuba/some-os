import ProgramLibrary

extension ProgramRefusal {
    /// Why a program did not start, as the user reads it after the program's name and `not started`.
    var reason: StaticString {
        switch self {
        case .noSuchProgram: "not installed"
        case .incomplete: "image is incomplete"
        case .tooLarge: "image is too large"
        case .noMemory: "no memory for the image"
        case .noStore: "the data disk cannot be read"
        }
    }
}
