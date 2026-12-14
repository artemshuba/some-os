/// Swift's allocation hook: the runtime calls it as `posix_memalign` for every object, array and
/// dictionary storage it makes.
///
/// It never fails: the runtime's only answer to a failure is a trap, and a panic with a reason says
/// more. The runtime calls it by its C name from code compiled apart, so it is a node of the call
/// graph `make test-exception-paths` walks; `@inline(never)` keeps any caller in the kernel's own
/// modules from folding it away too.
///
/// - Context: Thread; panics in any other.
@c(posix_memalign) @inline(never)
public func kernelAllocate(
    _ result: UnsafeMutablePointer<UnsafeMutableRawPointer?>,
    _ alignment: Int,
    _ byteCount: Int
) -> Int32 {
    unsafe result.pointee = KernelHeap.allocate(byteCount: byteCount, alignment: alignment)
    return 0
}

/// Swift's release hook: the runtime calls it as `free` when the last reference to an object, or
/// to an array's or a dictionary's storage, goes. Nil is ignored, as `free` does.
///
/// `@inline(never)` for the same reason as ``kernelAllocate(_:_:_:)``.
///
/// - Context: Thread; panics in any other.
@c(free) @inline(never)
public func kernelDeallocate(_ pointer: UnsafeMutableRawPointer?) {
    guard let pointer = unsafe pointer else {
        return
    }

    unsafe KernelHeap.deallocate(pointer)
}

/// Swift's hash seed: the runtime calls it as `arc4random_buf` once, for the seed of every
/// `Dictionary` and `Set`.
///
/// The bytes are constant, so iteration order is the same on every boot, which the boot tests want.
/// There is no defence against chosen keys, which nothing needs yet.
///
/// - Context: Thread.
@c(arc4random_buf)
public func kernelHashSeed(_ buffer: UnsafeMutableRawPointer, _ byteCount: Int) {
    unsafe buffer.initializeMemory(as: UInt8.self, repeating: hashSeedByte, count: byteCount)
}

/// The byte the hash seed is made of: any constant works.
private let hashSeedByte: UInt8 = 0x5a
