// expect-error: consumed more than once
import Drivers
import Support

/// Opens the early console twice from one boot authority: two owners of one UART. Compiled with the
/// kernel's flags, this file must fail, because the authority holds one ``EarlyConsoleGrant`` and
/// `open` consumes it, so the second move out of `authority.earlyConsole` is refused.
///
/// `make test-fixture` compiles it as far as SIL, where ownership is checked, and expects the error
/// on its first line. Without the second `open` it compiles cleanly. It is never part of the
/// kernel.
public func openTwice(_ authority: consuming BootAuthority) {
    var first = EarlyConsole.open(authority.earlyConsole)
    var second = EarlyConsole.open(authority.earlyConsole)
    first.write("a")
    second.write("b")
}
