import Arch
import Drivers
import Support

/// The last part of the boot: the timer ticks, its interrupts served by the handler, and the boot
/// waits for a few ticks before it ends.
///
/// - Context: Early boot, then thread context; called only by `kernelMain`'s steps.
enum BootTicks {
    /// What the timer's ticks need, taken by ``prepare(in:mappingInto:timer:writingTo:)`` and handed
    /// to the interrupt handler by ``start(_:)``.
    struct Devices: ~Copyable {
        /// The interrupt controller, with the timer's line enabled.
        var controller: InterruptController

        /// The timer, started.
        var timer: Timer

        /// The timer's interrupt line.
        let timerLine: InterruptLine
    }

    /// How many times a second the timer interrupts the kernel: a tick every 10 ms, so the boot sees its
    /// ticks in a fraction of a second, and the handler's cost stays negligible. Any rate up to the
    /// counter's frequency works. `KernelClock` turns durations into ticks with it.
    static let ticksPerSecond: UInt64 = 100

    /// The start of the timer line, before the timer's interrupt ID, the counter's frequency and the
    /// rate the timer ticks at.
    ///
    /// Part of the boot-test interface: the boot test requires a line that starts with this text, the
    /// ID of the timer's interrupt on the test machine and the words after it, `, counter at`:
    /// `TIMER_LINE_START` in mk/boot-lines.mk, which holds all three. Change it with this text and with
    /// ``writeTimerLine(interrupt:countsPerSecond:to:)``.
    private static let timerLineStart: StaticString = "timer interrupt "

    /// The start of a tick line, before the number of the tick.
    ///
    /// Part of the boot-test interface: the boot test requires the line of the last tick,
    /// `LAST_TICK_LINE` in mk/boot-lines.mk, which is this text and ``ticksBeforeEnd``. Change them
    /// together.
    private static let tickLineStart: StaticString = "tick "

    /// How many ticks the kernel waits for, printing each, before it ends the boot: enough to show the
    /// interrupt is taken, served and returned from more than once.
    ///
    /// Part of the boot-test interface: the boot tests require at least this many interrupts in QEMU's
    /// log, `TICK_INTERRUPTS` in mk/boot-lines.mk, and the line of the last of them, `LAST_TICK_LINE`.
    /// Change them together.
    private static let ticksBeforeEnd: UInt64 = 3

    /// Takes what the timer's ticks need: the interrupt controller and the timer's line from
    /// `devices`, mapping the controller's registers into `memory`, and the timer with
    /// `timerGrant`. Enables the line, writes the timer line and starts the timer; interrupts stay
    /// masked until ``start(_:)``. Panics with what is missing or refused otherwise.
    ///
    /// The timer's `compatible` name and the index of its interrupt are the CPU layer's facts, which
    /// this carries to the inventory unread.
    ///
    /// - Context: Early boot, with interrupts masked.
    static func prepare(
        in devices: inout DeviceInventory<DeviceTreeBlob>,
        mappingInto memory: inout KernelMemory,
        timer timerGrant: consuming TimerGrant,
        writingTo console: inout Console
    ) -> Devices {
        let controller = discoverInterruptController(in: &devices, mappingInto: &memory)
        let timerLine = discoverTimerLine(in: &devices)
        enable(timerLine, at: controller)

        var timer = Timer(timerGrant)
        writeTimerLine(interrupt: timerLine.id, countsPerSecond: timer.countsPerSecond, to: &console)
        startTimer(&timer)
        return Devices(controller: controller, timer: timer, timerLine: timerLine)
    }

    /// Has the timer tick: hands its devices to the interrupt handler, which unmasks interrupts.
    ///
    /// - Context: Early boot, with interrupts masked; they are unmasked when it returns.
    static func start(_ devices: consuming Devices) {
        InterruptPath.start(controller: devices.controller, timer: devices.timer, timerLine: devices.timerLine)
    }

    /// Waits until the timer has ticked ``ticksBeforeEnd`` times, and writes a line for each tick, in
    /// order.
    ///
    /// It reads the handler's count and, while nothing new has arrived, waits for an interrupt. A tick
    /// that arrives between the read and the wait is served at once; only its line waits for the next
    /// interrupt.
    ///
    /// - Important: Hangs when the timer never fires. The boot test's timeout catches that.
    /// - Context: Thread.
    static func wait(writingTo console: inout Console) {
        var ticksWritten: UInt64 = 0

        while ticksWritten < ticksBeforeEnd {
            if InterruptPath.tickCount > ticksWritten {
                ticksWritten += 1
                writeTickLine(ticksWritten, to: &console)
            } else {
                Machine.waitForInterrupt()
            }
        }
    }

    /// The interrupt controller claimed from `devices`; panics when the tree has none the kernel can
    /// drive.
    ///
    /// - Context: Early boot, with interrupts masked.
    private static func discoverInterruptController(
        in devices: inout DeviceInventory<DeviceTreeBlob>,
        mappingInto memory: inout KernelMemory
    ) -> InterruptController {
        do {
            return try InterruptController(discoveredIn: &devices, mappingInto: &memory)
        } catch {
            panic(error.reason)
        }
    }

    /// The timer's interrupt line, taken from its device tree node in `devices`; panics when the tree
    /// has no such node or no such interrupt.
    ///
    /// - Context: Early boot.
    private static func discoverTimerLine(in devices: inout DeviceInventory<DeviceTreeBlob>) -> InterruptLine {
        do {
            return try InterruptLine(
                discoveredIn: &devices,
                ofDeviceCompatibleWith: Timer.deviceTreeName,
                at: Timer.deviceTreeInterruptIndex
            )
        } catch {
            panic(error.reason)
        }
    }

    /// Has `controller` deliver `line`; panics when it cannot deliver the interrupt the device tree
    /// named.
    ///
    /// - Context: Early boot, with interrupts masked.
    private static func enable(_ line: borrowing InterruptLine, at controller: borrowing InterruptController) {
        do {
            try controller.enable(line)
        } catch {
            panic(error.reason)
        }
    }

    /// Starts `timer` at ``ticksPerSecond``; panics when its counter cannot tick that fast.
    ///
    /// - Context: Early boot, with interrupts masked.
    private static func startTimer(_ timer: inout Timer) {
        do {
            try timer.start(ticksPerSecond: ticksPerSecond)
        } catch {
            panic(error.reason)
        }
    }

    /// Writes the timer line: the ID of the timer's interrupt, how fast its counter runs, and how
    /// often it ticks.
    ///
    /// - Context: Early boot.
    private static func writeTimerLine(interrupt: InterruptID, countsPerSecond: UInt64, to console: inout Console) {
        console.writeDiagnostic(timerLineStart)
        console.write(decimal: interrupt.rawValue)
        console.write(", counter at ")
        console.write(decimal: countsPerSecond)
        console.write(" Hz, ticking at ")
        console.write(decimal: ticksPerSecond)
        console.write(" Hz\n")
    }

    /// Writes the line of tick number `tick`.
    ///
    /// - Context: Thread.
    private static func writeTickLine(_ tick: UInt64, to console: inout Console) {
        console.writeDiagnostic(tickLineStart)
        console.write(decimal: tick)
        console.write("\n")
    }
}
