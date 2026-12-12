/// Why a pointer handed back to a ``Heap`` is refused.
///
/// The heap traps on either: both are kernel bugs. The type exists so the host tests can see the
/// check refuse a pointer, which they cannot do with a trap.
enum HeapMisuse: Error, Equatable {
    /// The pointer is not the payload of a block the heap made: its header's check word is wrong.
    case notFromThisHeap

    /// The pointer's block is free: it was given back already.
    case alreadyFree
}
