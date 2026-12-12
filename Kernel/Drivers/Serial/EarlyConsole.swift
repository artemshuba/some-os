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
    /// Opens the console. The grant exists once, so the console is opened once.
    ///
    /// The grant carries no data: taking it is the proof that the caller holds the boot's one
    /// right to this port, and consuming it means nobody can use that right again. A second call
    /// does not compile, because there is no second grant to pass.
    ///
    /// - Context: Early boot.
    public static func open(_ grant: consuming EarlyConsoleGrant) -> PL011 {
        makePort()
    }

    /// A second owner of the same port.
    ///
    /// It brings the port up again, so the panic path prints whether or not the console was opened
    /// before.
    ///
    /// - Important: Only for `panic`. It is valid there because `panic` never returns, there is
    ///   one CPU and `panic` masks interrupts before it calls this, so the first owner never runs
    ///   again. Only one CPU runs today; once others do, `panic` must stop them first.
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
