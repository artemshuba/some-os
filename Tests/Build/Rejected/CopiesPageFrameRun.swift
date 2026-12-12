// expect-error: consumed more than once
import Support

/// Gives one run of page frames back twice, which would let the allocator hand the same frames to
/// two owners. Compiled with the kernel's flags, this file must fail: `free` consumes the
/// ``PageFrameRun``, so the second use of it is refused.
///
/// `make test-fixture` compiles it as far as SIL, where ownership is checked, and expects the error
/// on its first line. Without the second `free` it compiles cleanly. It is never part of the
/// kernel.
public func freeTwice(_ allocator: inout PageFrameAllocator, _ run: consuming PageFrameRun) {
    allocator.free(run)
    allocator.free(run)
}
