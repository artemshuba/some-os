/// Where `ProcessInfo` learns which system the program runs on. Nothing else reads the source of this
/// information, so a different source changes only this type.
///
/// Every program is built with the system's image today, so the identity it is compiled with
/// (`SystemIdentity`, compiled with each Swift program) is the one of the system that runs it. A
/// program built apart and loaded from a disk needs the running system to hand this to it when it
/// starts, in what describes the launch. Then the program sees the system that runs it, whatever
/// version it was built with.
enum RunningSystem {
    /// The system's name, `someOS`.
    static var name: String {
        SystemIdentity.name.description
    }

    /// The system's version as it is displayed, suffix included, as `0.1.0-dev`.
    static var version: String {
        SystemIdentity.version.description
    }
}
