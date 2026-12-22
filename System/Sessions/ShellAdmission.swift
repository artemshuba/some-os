import ShellSession

/// What the session made of a request to launch programs.
enum ShellAdmission: ~Copyable {
    /// The programs run, and their owner finishes them.
    case started(ForegroundProgram)

    /// Whether the programs run is known once the data disk was asked.
    case waiting(InstalledLaunch)

    /// Nothing was allocated. The interpreter is told why, and, for a refusal of one command, which one.
    case refused(ShellResult, stage: Int?)
}
