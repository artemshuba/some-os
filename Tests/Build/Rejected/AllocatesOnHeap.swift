// expect-error: cannot use allocating type

/// A class whose instances live on the heap. Compiled with the kernel's flags, this file must fail:
/// until the kernel has a heap, `-no-allocations` turns every allocation into a compile error.
///
/// `make test-fixture` compiles it and expects the error on its first line. It is never part of the
/// kernel. It is public so the compiler must generate its code: an internal type nothing calls
/// is dropped before the check and compiles cleanly.
public final class AllocatesOnHeap {
    /// A value to read back, so the instance is used.
    public var value = 0

    /// Creates an instance on the heap and reads its value: the allocation the compiler must refuse.
    public static func allocate() -> Int {
        AllocatesOnHeap().value
    }
}
