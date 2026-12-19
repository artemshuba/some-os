import Drivers
import Support

/// The direct image delegates grants and cleanup to the selected guest scenario.
enum SystemProfile {
    /// Runs once on the boot thread after all started cores have ticked.
    static func run(on machine: consuming DiscoveredMachine, cores: Int) -> Never {
        #if SELFTEST_NET
            NetworkDemonstration.run(over: machine.network, writingTo: &machine.console)
            endBoot(writingTo: machine.console)
        #elseif SELFTEST_TCP
            TransportDemonstration.run(
                over: machine.network, entropy: machine.entropy, writingTo: &machine.console)
            endBoot(writingTo: machine.console)
        #elseif GRAPHICS_DEMO
            GraphicsBoot.run(
                over: machine.gpu, keyboard: machine.keyboard, pointer: machine.pointer,
                cores: cores, memoryMiB: machine.memoryMiB, writingTo: &machine.console)
            endBoot(writingTo: machine.console)
        #elseif SELFTEST_DOMAIN_STOPS
            DomainStopsDemonstration.run(over: machine.entropy, writingTo: &machine.console)
            endBoot(writingTo: machine.console)
        #else
            DirectBoot.run(on: machine, cores: cores)
        #endif
    }
}

/// The message the kernel prints when it has booted as far as it can.
///
/// Part of the boot-test interface: `Tests/Boot/boot-test.sh` matches the system prefix and
/// this message together as its `PASS_MARKER`.
private let bootPassMarker: StaticString = "BOOT PASS"

/// The reason the kernel built with `-D SELFTEST_PANIC` gives for its deliberate panic.
///
/// Part of the boot-test interface: the panic test accepts a panic with exactly this reason,
/// `SELFTEST_PANIC_REASON` in mk/boot-lines.mk, and no other. Change both together.
private let deliberatePanicReason: StaticString = "deliberate panic for the boot test"

/// Ends a boot that got as far as it can: prints the pass marker and powers the machine off. The
/// kernel built with `-D SELFTEST_PANIC` panics here instead.
///
/// - Context: Thread. Never returns.
func endBoot(writingTo console: consuming Console) -> Never {
    #if SELFTEST_PANIC
        panic(deliberatePanicReason)
    #else
        console.writeDiagnostic(bootPassMarker)
        console.write("\n")
        powerOff()
    #endif
}
