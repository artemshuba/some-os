/// A request of the interpreter that waits for the data disk. The session answers it on a later turn, and reads the
/// console until then.
///
/// - Context: Boot thread.
struct PendingRequest {
    /// What the interpreter asked for.
    enum Kind {
        /// To launch programs, at least one of which may be installed.
        case launch(InstalledLaunch)

        /// To describe an installed program for `help`.
        case catalogEntry(ProgramInquiry)
    }

    /// The life that asked, and the only one that gets the answer.
    let endpoint: ShellEndpoint

    let kind: Kind
}
