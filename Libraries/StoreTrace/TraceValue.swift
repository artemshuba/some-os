/// What a name stands for in a trace.
public enum TraceValue: Equatable, Sendable {
    /// A value stored whole.
    case document(TraceDocument)

    /// A value read and written by parts.
    case large(TraceLarge)
}
