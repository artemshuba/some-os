// expect-error: closure with uninhabited return type 'Never' is missing call to another never-returning function
import Arch
import Drivers
import Support

/// Takes the panic path's second owner of the console and goes on running beside the first.
/// Compiled with the kernel's flags, this file must fail: `stealForPanic` hands the port only to a
/// closure that never returns, so code that holds a second owner has stopped the kernel.
///
/// `make test-fixture` compiles it as far as SIL and expects the error on its first line. With a
/// call to `Machine.powerOff()` at the end of the closure it compiles cleanly. It is never part of
/// the kernel.
public func writeAndCarryOn() {
    EarlyConsole.stealForPanic { port in
        var console = port
        console.write("a second owner that goes on running")
    }
}
