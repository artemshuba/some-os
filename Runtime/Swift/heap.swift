/// `posix_memalign` for a request with an alignment the heap does not accept: C's `EINVAL`.
private let badAlignmentCode: Int32 = 22

/// `posix_memalign` for a request there is no memory for: C's `ENOMEM`.
private let outOfMemoryCode: Int32 = 12

/// The program's heap: one ``BoxHeap``, which the two C functions below give Swift's runtime to allocate
/// through. The kernel has its own two, over its own heap
/// (`Kernel/Core/Memory/KernelHeap+RuntimeHooks.swift`); both heaps keep their blocks the same way.
///
/// This file and the heap's own are a module of their own, which no program imports: a program
/// allocates by writing Swift. The linker drops all of it from a program that never does.
///
/// Exempted from the compiler's check by hand: a program has one thread, and only the two functions
/// below touch the heap, neither of which calls back into Swift that allocates.
nonisolated(unsafe) private var heap = BoxHeap()

/// Swift's allocation hook: the runtime calls it as `posix_memalign` for every object, array and
/// string storage it makes. On a failure `result` stays as it was, which the runtime set to nil, and
/// it traps on that nil.
@c(posix_memalign) @inline(never)
public func applicationAllocate(
    _ result: UnsafeMutablePointer<UnsafeMutableRawPointer?>,
    _ alignment: Int,
    _ byteCount: Int
) -> Int32 {
    do throws(BoxHeapRefusal) {
        // The runtime passes a variable of its own, live for the call.
        unsafe result.pointee = try heap.allocate(byteCount: byteCount, alignment: alignment) { pageCount in
            unsafe heap_grow(UInt(pageCount))
        }

        return 0
    } catch {
        switch error {
        case .badAlignment: return badAlignmentCode
        case .outOfMemory: return outOfMemoryCode
        }
    }
}

/// Swift's release hook: the runtime calls it as `free` when the last reference to an object, or to an
/// array's or a string's storage, goes. Nil is ignored, as `free` does. A pointer the heap did not give
/// out, or already took back, ends the program.
@c(free) @inline(never)
public func applicationDeallocate(_ pointer: UnsafeMutableRawPointer?) {
    guard let pointer = unsafe pointer else {
        return
    }

    do throws(HeapMisuse) {
        // The heap checks the pointer before it changes anything.
        try unsafe heap.deallocate(pointer)
    } catch {
        heap_refuse_pointer()
    }
}
