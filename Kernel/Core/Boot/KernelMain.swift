import Arch

/// The first Swift code to run. The bottom layer calls it once, on the boot stack.
///
/// - Context: Early boot. Never returns.
@c(kernelMain)
public func kernelMain() -> Never {
    Machine.powerOff()
}
