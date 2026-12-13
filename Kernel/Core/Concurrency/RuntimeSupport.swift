// The C names Swift's concurrency runtime calls, besides the heap's hooks in `KernelHeap.swift`.
//
// The runtime is C++ compiled apart (`Tools/build-concurrency.sh`), so it reaches these by name;
// the linker keeps only those today's image calls. Each is a node of the call graph
// `make test-exception-paths` walks, and every one is thread context only.

/// The alignment `malloc` promises on AArch64: that of `max_align_t`.
private let mallocAlignment = 16

private let abortReason: StaticString = "the concurrency runtime aborted"
private let pureVirtualReason: StaticString = "the concurrency runtime called a pure virtual function"
private let unrecoverableReason: StaticString = "the concurrency runtime reported a fatal error"

/// `malloc`, over the kernel heap. It never fails, as ``kernelAllocate(_:_:_:)`` never does.
///
/// - Context: Thread; panics in any other.
@c(malloc) @inline(never)
public func kernelMalloc(_ byteCount: Int) -> UnsafeMutableRawPointer? {
    var block: UnsafeMutableRawPointer? = nil

    // Valid: `block` lives until the call returns, which is all `kernelAllocate` writes it in.
    _ = unsafe kernelAllocate(&block, mallocAlignment, byteCount)
    return unsafe block
}

/// `abort`: the runtime's answer to a broken invariant, after its diagnostic.
@c(abort) @inline(never)
public func kernelAbort() -> Never {
    panic(abortReason)
}

/// What a C++ virtual call with no body lands in; reaching it is a bug in the runtime.
@c(__cxa_pure_virtual) @inline(never)
public func kernelPureVirtual() -> Never {
    panic(pureVirtualReason)
}

/// `memset_s`: fills the first `min(size, count)` bytes of `destination` with the low byte of
/// `value`. The runtime clears task memory with it; it always succeeds.
@c(memset_s) @inline(never)
public func kernelFillSecurely(
    _ destination: UnsafeMutableRawPointer?,
    _ size: Int,
    _ value: Int32,
    _ count: Int
) -> Int32 {
    if let destination = unsafe destination {
        // Valid by `memset_s`'s contract: `destination` holds at least `size` bytes.
        unsafe destination.initializeMemory(
            as: UInt8.self, repeating: UInt8(truncatingIfNeeded: value), count: min(size, count))
    }

    return 0
}

/// `strlen`: the number of bytes before the terminating zero.
@c(strlen) @inline(never)
public func kernelStringLength(_ string: UnsafePointer<CChar>) -> Int {
    var length = 0

    // Valid by `strlen`'s contract: `string` is terminated by a zero byte.
    while unsafe string[length] != 0 {
        length += 1
    }

    return length
}

/// `strncpy`: copies `source` up to its terminating zero or `count` bytes, whichever comes first,
/// and pads the rest of the `count` bytes with zeros.
@c(strncpy) @inline(never)
public func kernelCopyString(
    _ destination: UnsafeMutablePointer<CChar>,
    _ source: UnsafePointer<CChar>,
    _ count: Int
) -> UnsafeMutablePointer<CChar> {
    var index = 0

    // Valid by `strncpy`'s contract: `destination` holds `count` bytes, and `source` is terminated
    // or holds `count` bytes.
    while index < count, unsafe source[index] != 0 {
        unsafe destination[index] = unsafe source[index]
        index += 1
    }

    while index < count {
        unsafe destination[index] = 0
        index += 1
    }

    return unsafe destination
}

/// `puts`: the runtime prints with it only on its fatal paths, which call `abort` next. The
/// message is lost: `panic` takes a static reason.
@c(puts) @inline(never)
public func kernelPrintLine(_ string: UnsafePointer<CChar>) -> Int32 {
    panic(unrecoverableReason)
}

/// `vprintf`, for the same fatal paths as ``kernelPrintLine(_:)``. A `va_list` is a 32-byte
/// structure on AArch64, which AAPCS64 passes by reference, so a pointer stands for it.
@c(vprintf) @inline(never)
public func kernelPrintFormatted(_ format: UnsafePointer<CChar>, _ arguments: UnsafeMutableRawPointer?) -> Int32 {
    panic(unrecoverableReason)
}

/// `vsnprintf`, for the same fatal paths as ``kernelPrintLine(_:)``.
@c(vsnprintf) @inline(never)
public func kernelFormat(
    _ buffer: UnsafeMutablePointer<CChar>?,
    _ size: Int,
    _ format: UnsafePointer<CChar>,
    _ arguments: UnsafeMutableRawPointer?
) -> Int32 {
    panic(unrecoverableReason)
}
