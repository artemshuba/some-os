import Platform
import Support

/// The console the kernel writes to before it knows what devices the machine has.
///
/// It is a PL011 port at the registers the platform names, `Platform.earlyConsoleRegisters`: the
/// one device the kernel assumes instead of finding it in the device tree, because it must print
/// before and while it reads the tree.
///
/// - Context: Early boot, and inside `panic`, whenever that is called.
public enum EarlyConsole {
    /// Opens the console.
    ///
    /// - Context: Early boot. Called once, by `kernelMain`.
    public static func open() -> PL011 {
        makePort()
    }

    /// A second owner of the same port.
    ///
    /// It brings the port up again, so the panic path prints whether or not the console was opened
    /// before.
    ///
    /// - Important: Only for `panic`. It is valid there because `panic` never returns, there is
    ///   one CPU and interrupts are masked, so the first owner never runs again. `panic` itself
    ///   establishes none of the last two: they hold because the kernel runs one CPU with
    ///   interrupts masked throughout. Once interrupts are unmasked, `panic` must mask them before
    ///   it calls this, and once other CPUs run, it must stop them first.
    /// - Context: Inside `panic` only.
    public static func stealForPanic() -> PL011 {
        makePort()
    }

    /// Makes the port's region and hands it to the driver.
    private static func makePort() -> PL011 {
        let region = MMIORegion(identityMapped: Platform.earlyConsoleRegisters)

        // The window is the platform's constant, so a driver that refuses it means the kernel
        // itself is wrong, not the machine.
        do {
            return try PL011(registers: region)
        } catch {
            preconditionFailure("the early console's window is smaller than a PL011's register block")
        }
    }
}
