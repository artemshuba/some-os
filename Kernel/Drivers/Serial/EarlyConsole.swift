import Platform
import Support
import Synchronization

/// Where the discovered console's registers start, once the device tree has given them. Written
/// once, by ``EarlyConsole/consoleMoved(to:)``, before ``discoveredConsoleByteCount``.
///
/// An `Atomic` because that is Swift 6's safe way to hold a mutable global, with no `unsafe`.
private let discoveredConsoleStart = Atomic<UInt64>(0)

/// The size of the discovered console's register window in bytes; zero until the device tree has
/// given it. Written after ``discoveredConsoleStart``, so a reader that finds it set finds the start
/// set too. A window from the device tree is never empty, so zero means "not discovered".
private let discoveredConsoleByteCount = Atomic<UInt64>(0)

/// The console the kernel writes to before it knows what devices the machine has.
///
/// It is a PL011 port at the registers the platform names, `Platform.earlyConsoleRegisters`: the
/// one device the kernel assumes instead of finding it in the device tree, because it must print
/// before and while it reads the tree. Once the device tree has given the console's registers, the
/// discovered ``Console`` takes its place, and `panic` prints there.
///
/// Its registers are reachable only once `Machine.prepareEarlyConsole()` has mapped them, the first
/// thing `kernelMain` does; this layer cannot call it, so it is each member's precondition.
///
/// - Context: Early boot, and inside `panic`, whenever that is called; always after
///   `Machine.prepareEarlyConsole()`.
public enum EarlyConsole {
    /// Opens the console. The grant exists once, so the console is opened once.
    ///
    /// The grant carries no data: taking it is the proof that the caller holds the boot's one
    /// right to this port, and consuming it means nobody can use that right again. A second call
    /// does not compile, because there is no second grant to pass.
    ///
    /// - Context: Early boot.
    public static func open(_ grant: consuming EarlyConsoleGrant) -> PL011 {
        makePort(at: Platform.earlyConsoleRegisters)
    }

    /// Runs `body` with a second owner of the console's port: the early console's until the
    /// device tree has given the console's registers, the discovered console's after.
    ///
    /// It brings the port up again, so `body` prints whether or not the console was opened before.
    /// Neither `body` nor this function returns, so the first owner never runs again: a `body` that
    /// could return is the compile error "closure with uninhabited return type 'Never' is missing
    /// call to another never-returning function on all paths".
    ///
    /// - Important: Only for `panic`. It is valid there because there is one CPU and `panic` masks
    ///   interrupts before it calls this, so nothing else runs while `body` holds the port. Once
    ///   other CPUs run, `panic` must stop them first.
    /// - Context: Any, with interrupts masked. Only `panic` calls it.
    public static func stealForPanic(_ body: (consuming Console) -> Never) -> Never {
        body(makePanicPort())
    }

    /// Records where the discovered console's registers are, so `panic` prints there from now on.
    ///
    /// - Context: Early boot. Called once, by the discovered console's initializer, with
    ///   interrupts masked.
    static func consoleMoved(to registers: Range<PhysicalAddress>) {
        let byteCount = registers.upperBound.rawValue - registers.lowerBound.rawValue
        discoveredConsoleStart.store(registers.lowerBound.rawValue, ordering: .relaxed)
        discoveredConsoleByteCount.store(byteCount, ordering: .relaxed)
    }

    /// The port `panic` prints on: at the discovered console's registers once they are known, at
    /// the platform's until then.
    private static func makePanicPort() -> PL011 {
        let byteCount = discoveredConsoleByteCount.load(ordering: .relaxed)
        guard byteCount != 0 else {
            return makePort(at: Platform.earlyConsoleRegisters)
        }

        let start = PhysicalAddress(discoveredConsoleStart.load(ordering: .relaxed))
        return makePort(at: start..<start.advanced(by: byteCount))
    }

    /// Makes the port's region at `registers` and hands it to the driver.
    private static func makePort(at registers: Range<PhysicalAddress>) -> PL011 {
        let region = MMIORegion(identityMapped: registers)

        // The window is the platform's constant, or one the driver has already accepted from the
        // device tree, so a driver that refuses it means the kernel itself is wrong, not the
        // machine.
        do {
            return try PL011(registers: region)
        } catch {
            preconditionFailure("the console's window is smaller than a PL011's register block")
        }
    }
}
