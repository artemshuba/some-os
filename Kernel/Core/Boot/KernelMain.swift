import Arch
import Drivers
import Support

/// The line the kernel prints when it has booted as far as it can: the boot test's pass marker.
///
/// Part of the boot-test interface: `Tests/Boot/boot-test.sh` matches this exact line as its
/// `PASS_MARKER`. Change both together.
private let bootPassMarker: StaticString = "SwiftOS: BOOT PASS"

/// The first Swift code to run. The bottom layer calls it once, on the boot stack.
///
/// It opens the console, checks that the machine started the kernel in a state it supports, and
/// says where it runs. The normal kernel then prints the boot test's pass marker and powers the
/// machine off. Two self-test variants, built with `-D SELFTEST_PANIC` or `-D SELFTEST_HANG`, end
/// in a panic or a hang instead, so the boot test can show that it tells those apart from a pass.
///
/// - Context: Early boot. Never returns.
@c(kernelMain)
public func kernelMain() -> Never {
    var console = EarlyConsole.open()

    do {
        try Machine.verifyStartState()
    } catch {
        panic(error.reason)
    }

    // The banner's start is part of the boot-test interface: the hang test requires a line that
    // starts with it, `BANNER_LINE_START` in the Makefile.
    console.write("SwiftOS: running on ")
    Machine.writeDescription(to: &console)
    console.write("\n")

    #if SELFTEST_PANIC
        // The reason is part of the boot-test interface: the panic test requires exactly this
        // text, `SELFTEST_PANIC_REASON` in the Makefile.
        panic("deliberate panic for the boot test")
    #elseif SELFTEST_HANG
        Machine.halt()
    #else
        console.write(bootPassMarker)
        console.write("\n")
        Machine.powerOff()
    #endif
}
