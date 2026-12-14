import ArchAssembly
import Support

/// The cores' own timers. On this CPU each is the EL1 virtual timer of the Arm Generic Timer.
///
/// The system counter advances ``countsPerSecond`` times a second, and a timer's condition is met
/// while the virtual count is at or past its deadline (Arm DDI 0487 M.d, D12.2.4.1). While it is
/// met and the timer runs, the timer asserts its interrupt and keeps it asserted: the interrupt is
/// level-sensitive. So the handler must move the deadline before it ends the interrupt, and
/// ``acknowledgeTick()`` moves it one period on from the previous deadline, not from the current
/// count, so the ticks do not drift.
///
/// Every core has a timer of its own, at the same system registers (D12.1.1), and one `Timer`
/// stands for them all: the one value it keeps, the period, is the same for every core, and the
/// deadline is kept where each core's timer keeps it, in its `CNTV_CVAL_EL0`. So each operation
/// acts on the timer of the core that runs it, and every operation but
/// ``start(ticksPerSecond:)`` only borrows the value: cores may share it.
///
/// The virtual timer and not the physical one, because it is the one a kernel at EL1 can use in
/// every placement: a hypervisor at EL2 keeps the EL1 physical timer to itself whenever it clears
/// `CNTHCTL_EL2.EL1PCEN`, and can trap the virtual timer only with `FEAT_ECV`: `EL1TVT`, bit 13,
/// traps the virtual timer's registers, and `EL1TVCT`, bit 14, traps the read of `CNTVCT_EL0` that
/// ``start(ticksPerSecond:)`` makes (D24.10.2). QEMU's `virt` machine has no EL2, so none of this
/// applies there.
///
/// The authority holds one ``TimerGrant`` and making a timer consumes it, so there is one `Timer`,
/// whose rate the boot core sets.
public struct Timer: ~Copyable {
    // MARK: - Device tree

    /// The `compatible` name of the device tree node that describes the timer's interrupts: the
    /// per-CPU architected timer of an Armv8 CPU (Linux v6.12
    /// `Documentation/devicetree/bindings/timer/arm,arch_timer.yaml`, `compatible`). QEMU's `virt`
    /// machine lists it first in its `timer` node (observed in the device tree QEMU 11.1.4 dumps).
    public static let deviceTreeName: StaticString = "arm,armv8-timer"

    /// Which entry of that node's `interrupts` is this timer's, counting from zero: the third,
    /// "virtual timer irq" (Linux v6.12 `Documentation/devicetree/bindings/timer/arm,arch_timer.yaml`,
    /// `interrupts`). QEMU's `virt` machine gives `<1 11 0x104>` there, private interrupt 11
    /// (observed in the device tree QEMU 11.1.4 dumps).
    public static let deviceTreeInterruptIndex = 2

    // MARK: - Registers

    /// `CNTV_CTL_EL0` with `ENABLE`, bit 0, set and `IMASK`, bit 1, clear: the timer runs and its
    /// interrupt is not masked (Arm DDI 0487 M.d, D24.10.28).
    private static let runningControl: UInt64 = 1 << 0

    /// `CNTV_CTL_EL0` with `ENABLE` clear: the timer's output signal is off (Arm DDI 0487 M.d,
    /// D24.10.28).
    private static let stoppedControl: UInt64 = 0

    // MARK: - State

    /// How many counts one tick lasts, on every core; zero until ``start(ticksPerSecond:)``.
    private var countsPerTick: UInt64 = 0

    /// How many times the counter advances each second, as the firmware programmed it: 62 500 000
    /// on QEMU's `virt` machine (observed).
    public var countsPerSecond: UInt64 {
        Machine.counterFrequency
    }

    // MARK: - Initialization

    /// Takes the timers and stops the calling core's. It stays stopped until
    /// ``start(ticksPerSecond:)``.
    ///
    /// `CNTV_CTL_EL0.ENABLE` resets to an unknown value (Arm DDI 0487 M.d, D24.10.28), so the timer
    /// is stopped explicitly rather than assumed stopped.
    ///
    /// - Context: Early boot.
    public init(_ grant: consuming TimerGrant) {
        arch_set_virtual_timer_control(Self.stoppedControl)
    }

    // MARK: - Ticking

    /// Sets the rate for every core, `ticksPerSecond` ticks a second, and starts the calling core's
    /// timer at it.
    ///
    /// The first tick is due one period from now. A rate that does not divide the counter's
    /// frequency gives ticks slightly faster than asked, by less than one count each.
    ///
    /// - Context: Early boot, with interrupts masked.
    /// - Important: Throws without starting the timer when `ticksPerSecond` is zero or above
    ///   ``countsPerSecond``, which includes a counter whose frequency reads zero.
    public mutating func start(ticksPerSecond: UInt64) throws(TimerError) {
        let countsPerSecond = countsPerSecond
        guard ticksPerSecond > 0, countsPerSecond >= ticksPerSecond else {
            throw .unsupportedRate(ticksPerSecond: ticksPerSecond, countsPerSecond: countsPerSecond)
        }

        countsPerTick = countsPerSecond / ticksPerSecond
        startOnThisCore()
    }

    /// Starts the calling core's timer at the rate ``start(ticksPerSecond:)`` set: its first tick
    /// is due one period from now.
    ///
    /// - Context: A core's start, with interrupts masked.
    /// - Important: Traps when ``start(ticksPerSecond:)`` has not run: there is no rate yet.
    public borrowing func startOnThisCore() {
        precondition(countsPerTick > 0, "a core's timer must start after the rate is set")

        // The deadline is written before the timer is enabled, so the timer never runs against a
        // stale one: a core's `CNTV_CVAL_EL0` holds an unknown value until it is written. The
        // 64-bit count does not wrap for centuries; `&+` keeps the arithmetic from trapping all the
        // same.
        arch_set_virtual_timer_deadline(arch_virtual_count() &+ countsPerTick)
        arch_set_virtual_timer_control(Self.runningControl)
    }

    /// Moves the calling core's deadline one period on, which withdraws its interrupt until the
    /// counter gets there.
    ///
    /// The new deadline is in effect when this returns, so the caller may end the interrupt at
    /// the controller right after.
    ///
    /// - Context: Interrupt.
    public borrowing func acknowledgeTick() {
        arch_set_virtual_timer_deadline(arch_virtual_timer_deadline() &+ countsPerTick)
    }
}
