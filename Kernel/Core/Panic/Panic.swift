import Arch
import Drivers
import Support

/// Stops the kernel: prints what was violated and where, then powers the machine off.
///
/// The one panic entry point. It prints one line, `SwiftOS: PANIC: <reason> (<file>:<line>)`, on a
/// second owner of the early console, so it works whoever holds the console and whether or not it
/// was opened. If the machine does not power off, it halts.
///
/// - Context: Any. Never returns.
public func panic(_ reason: StaticString, file: StaticString = #fileID, line: UInt = #line) -> Never {
    var console = EarlyConsole.stealForPanic()

    console.write("SwiftOS: PANIC: ")
    console.write(reason)
    console.write(" (")
    console.write(file)
    console.write(":")
    console.write(decimal: line)
    console.write(")\n")

    Machine.powerOff()
}
