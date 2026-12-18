/// One of the three numbers of a ``VersionNumber``, in the order they are written.
public enum VersionPart: Equatable, Sendable {
    /// The first number, which changes when programs written for the old version may no longer work.
    case major

    /// The second number, which changes when the system gains something.
    case minor

    /// The third number, which changes for a fix.
    case patch
}
