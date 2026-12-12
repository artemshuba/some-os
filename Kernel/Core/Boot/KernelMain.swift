import Arch
import Drivers
import Support

/// The line the kernel prints when it has booted as far as it can: the boot test's pass marker.
///
/// Part of the boot-test interface: `Tests/Boot/boot-test.sh` matches this exact line as its
/// `PASS_MARKER`. Change both together.
private let bootPassMarker: StaticString = "SwiftOS: BOOT PASS"

/// The start of the banner line, which every kernel prints once Swift runs, before the line says
/// where the kernel runs.
///
/// Part of the boot-test interface: the hang test requires a line that starts with this text,
/// `BANNER_LINE_START` in the Makefile, so a kernel that hangs before Swift runs does not pass for
/// the deliberate halt. Change both together.
private let bannerLineStart: StaticString = "SwiftOS: running on "

/// The reason the kernel built with `-D SELFTEST_PANIC` gives for its deliberate panic.
///
/// Part of the boot-test interface: the panic test accepts a panic with exactly this reason,
/// `SELFTEST_PANIC_REASON` in the Makefile, and no other. Change both together.
private let deliberatePanicReason: StaticString = "deliberate panic for the boot test"

/// The first Swift code to run. The bottom layer calls it once, on the boot stack.
///
/// It takes the boot's one authority over the machine, opens the console with the authority's
/// grant for it, checks that the machine started the kernel in a state it supports, and says where
/// it runs. The normal kernel then prints the boot test's pass marker and powers the
/// machine off. Self-test variants, built with `-D SELFTEST_PANIC`, `-D SELFTEST_HANG`,
/// `-D SELFTEST_TRAP` or `-D SELFTEST_FAULT`, end in a panic, a hang, a failed run-time check or a
/// CPU fault instead, so the boot tests can show that each is told apart from a pass.
///
/// - Context: Early boot. Never returns.
@c(kernelMain)
public func kernelMain() -> Never {
    // Nothing else may take the authority, so finding it gone means the kernel's own wiring is
    // wrong. The panic still prints: it takes the console over without a grant.
    guard let authority = BootAuthority.takeOnce() else {
        panic("the boot authority was taken before kernelMain")
    }

    var console = EarlyConsole.open(authority.earlyConsole)

    do {
        try Machine.verifyStartState()
    } catch {
        panic(error.reason)
    }

    console.write(bannerLineStart)
    Machine.writeDescription(to: &console)
    console.write("\n")

    #if SELFTEST_PANIC
        panic(deliberatePanicReason)
    #elseif SELFTEST_HANG
        Machine.halt()
    #elseif SELFTEST_TRAP
        // A failed run-time check, which the compiler turns into a trap instruction: the trap test
        // requires the fault line of a failed run-time check, whose pc is this line.
        preconditionFailure("deliberate trap for the boot test")
    #elseif SELFTEST_FAULT
        // Half a line, then a CPU fault: the fault test requires this exact text as a line of its
        // own, then the fault line of a data abort.
        console.write("SwiftOS: about to read ")
        Machine.faultOnPurpose()
    #else
        console.write(bootPassMarker)
        console.write("\n")
        Machine.powerOff()
    #endif
}
