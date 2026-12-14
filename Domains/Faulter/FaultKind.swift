/// The way a ``Faulter`` fails.
public enum FaultKind: Sendable, BitwiseCopyable {
    /// Adds its number to itself, which overflows.
    case overflow

    /// Reads its number as an index into three elements, past the end.
    case indexOutOfRange

    /// Recurses from its number without end, until its stack overflows.
    case recursion

    /// Keeps arrays of its number of elements until its heap runs out.
    case hoarding

    /// Recurses from its number without end, asking the kernel for a channel at every level, so
    /// that it calls the kernel with its stack nearly full until its stack overflows.
    case diving
}
