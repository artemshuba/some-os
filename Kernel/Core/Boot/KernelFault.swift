import Arch

/// Called by the bottom layer when the CPU takes an exception the kernel does not return from.
///
/// `vector` is a number only because a C symbol cannot carry a Swift value; the first Swift code
/// that sees it, ``Machine/fault(vector:)``, turns it into a ``Fault``.
///
/// - Context: Any, with interrupts masked, on the fault stack. Never returns.
@c(kernelFault)
public func kernelFault(_ vector: UInt64) -> Never {
    ExceptionContext.enter()
    panic(Machine.fault(vector: vector))
}
