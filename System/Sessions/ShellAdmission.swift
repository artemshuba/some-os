import ShellSession

/// What the session made of a request to launch a program.
enum ShellAdmission: ~Copyable {
    /// The program runs, and its owner finishes it.
    case started(ForegroundProgram)

    /// Nothing was allocated. The interpreter is told why.
    case refused(ShellResult)
}
