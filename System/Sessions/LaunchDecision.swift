import ProgramLibrary
import ShellSession
import Support

/// What a request for programs comes to, before anything is allocated for them.
enum LaunchDecision {
    /// What a stage runs.
    enum Program {
        /// A command the system ships.
        case shipped(ShellProgram)

        /// A program of the data disk, whose image is still there.
        case installed(ProgramEntry)
    }

    /// A program the profile grants, and the words it gets.
    struct Stage {
        /// The name the user typed, which is the program's own.
        let name: [UInt8]

        let program: Program
        let words: BoxArguments
    }

    /// The profile grants every program, in the order of the request.
    case granted([Stage])

    /// Nothing runs. The interpreter is told why, and, for a refusal of one command, which one.
    case refused(ShellResult, stage: Int?)
}
