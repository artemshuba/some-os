import Arch

/// Called by the bottom layer when the CPU takes an exception the kernel does not return from.
///
/// `vector` is a number only because a C symbol cannot carry a Swift value; the first Swift code
/// that sees it, ``Machine/fault(vector:)``, turns it into a ``Fault``.
///
/// A fault in a typed domain's own code that the kernel can contain ends that domain's job instead:
/// the domain's thread goes on at its resume point (``OwnCode/contain(_:)``), and this never returns
/// to its caller either way. Not when an exception was already being handled: an interrupt's
/// handler is the kernel's, whichever thread it interrupted.
///
/// - Context: Any, with interrupts masked, on the fault stack. Never returns.
@c(kernelFault)
public func kernelFault(_ vector: UInt64) -> Never {
    let wasHandlingException = ExceptionContext.isActive
    ExceptionContext.enter()
    let fault = Machine.fault(vector: vector)

    if !wasHandlingException {
        OwnCode.contain(fault)
    }

    panic(fault)
}
