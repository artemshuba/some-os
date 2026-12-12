// expect-error: initializer is inaccessible due to 'fileprivate' protection level
import Drivers
import Support

/// Makes an ``EarlyConsoleGrant`` by hand to open the early console without the boot authority.
/// Compiled with the kernel's flags, this file must fail: only `BootAuthority.swift` can make a
/// grant, because the grant's initializer is file-private.
///
/// `make test-fixture` compiles it and expects the error on its first line. With the grant taken
/// from a `BootAuthority` parameter instead, it compiles cleanly. It is never part of the kernel.
public func forge() {
    var console = EarlyConsole.open(EarlyConsoleGrant())
    console.write("a")
}
