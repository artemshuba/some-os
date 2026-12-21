import ShellSession
import Support

/// What a request for programs comes to, before anything is allocated for them.
enum LaunchDecision {
    /// A command the profile grants, and the words it gets.
    struct Stage {
        let grant: ShellProgram
        let words: BoxArguments
    }

    /// The profile grants every command, in the order of the request.
    case granted([Stage])

    /// Nothing runs. The interpreter is told why, and, for a refusal of one command, which one.
    case refused(ShellResult, stage: Int?)
}
