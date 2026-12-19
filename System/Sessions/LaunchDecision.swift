import ShellSession
import Support

/// What a request for a program comes to, before anything is allocated for it.
enum LaunchDecision {
    /// The profile grants the program, which gets these words.
    case granted(ShellProgram, BoxArguments)

    /// Nothing runs. The interpreter is told why.
    case refused(ShellResult)
}
