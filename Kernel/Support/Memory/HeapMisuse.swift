/// Why a pointer handed back to a ``BlockHeap`` is refused.
///
/// Either is a bug of whoever handed it back, and ends them: the kernel's ``Heap`` traps, and the
/// runtime of a program in a box ends the program.
public enum HeapMisuse: Error, Equatable {
    /// The pointer is not the payload of a block the heap made: its header's check word is wrong.
    case notFromThisHeap

    /// The pointer's block is free: it was given back already.
    case alreadyFree
}
