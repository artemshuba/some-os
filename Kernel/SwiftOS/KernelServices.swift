/// What a capability asks of the kernel: the one way from this module into the kernel's own.
///
/// The kernel's module sits above this one, so this module cannot name it. The kernel installs an
/// instance in ``KernelLink/services`` before any domain runs, and every capability's operation
/// goes through it. Each method is a kernel entry: the kernel counts it as kernel code, not the
/// domain's, for as long as it runs.
package protocol KernelServices: AnyObject {
    /// Writes `line` and a line ending to the console channel of `slot`.
    func write(_ line: String, toConsole slot: Int)
}
