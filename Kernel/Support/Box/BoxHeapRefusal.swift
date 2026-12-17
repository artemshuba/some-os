/// Why a ``BoxHeap`` gives out no block. Either way the heap is as it was before the request.
public enum BoxHeapRefusal: Error, Equatable {
    /// The alignment is not one the heap accepts.
    case badAlignment

    /// The box cannot have as much memory, or not any more.
    case outOfMemory
}
