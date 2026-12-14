import SwiftOS

/// A driver domain: it drives the machine's real-time clock, an Arm PL031, through the registers and
/// the interrupt line it was granted, and nothing else.
///
/// The PL031 counts seconds and interrupts when its count equals its match register, holding the
/// interrupt until it is cleared (Arm DDI 0224C, 2.1 and 3.3). The clock sets an alarm for the next
/// second and waits for it with `await`, as for a message.
///
/// It is started twice with the same grant, and tells its lives apart by the device: the first life
/// finds the alarm's interrupt masked, as at reset, sets an alarm and faults on purpose while it
/// waits for it, so that the kernel must take the line back with a wait in it; the second finds the
/// alarm its first life left, waits for that one, then sets its own and waits for that.
public enum Clock: DomainProgram {
    public static let name: StaticString = "clock"

    /// The `compatible` name of the device it drives: the PL031, as QEMU's `virt` machine names its
    /// one, `pl031@9010000` (observed in `Tests/SupportTests/DeviceTree/Fixtures/qemu-virt.dtb`).
    public static let deviceTreeName: StaticString = "arm,pl031"

    /// `RTCDR`, the count, read-only (Arm DDI 0224C, 3.3.1).
    private static let dataOffset = 0x000

    /// `RTCMR`, the match register (Arm DDI 0224C, 3.3.2).
    private static let matchOffset = 0x004

    /// `RTCIMSC`, bit 0 set: the alarm interrupts (Arm DDI 0224C, 3.3.5 and 2.3.3).
    private static let interruptMaskOffset = 0x010

    /// `RTCRIS`, bit 0: the count has equalled the match and the interrupt was not cleared since,
    /// whether or not it is masked (Arm DDI 0224C, 3.3.6).
    private static let rawStatusOffset = 0x014

    /// `RTCICR`, write-only: writing bit 0 clears the interrupt (Arm DDI 0224C, 3.3.8).
    private static let interruptClearOffset = 0x01c

    /// Bit 0, the one bit of `RTCIMSC`, `RTCRIS` and `RTCICR`.
    private static let alarmBit: UInt32 = 1

    public static func run(_ grant: borrowing ClockGrant) async {
        if grant.registers.load(at: interruptMaskOffset) & alarmBit == 0 {
            await faultWhileWaiting(grant)
        } else {
            await wakeAtAlarms(grant)
        }
    }

    /// The first life: sets an alarm, and faults on purpose in another task while this one waits
    /// for it.
    private static func faultWhileWaiting(_ grant: borrowing ClockGrant) async {
        setAlarm(grant.registers)
        await grant.console.write("set an alarm, and faults on purpose while it waits for it")

        // The task runs once this one waits: a domain's jobs run one at a time, on its thread.
        Task { faultOnPurpose() }
        _ = try? await grant.interrupt.next()
        await grant.console.write("woke from its alarm before its fault")
    }

    /// The second life: waits for the alarm the first life left, then sets its own and waits for it,
    /// checking each time that the count has reached the match.
    private static func wakeAtAlarms(_ grant: borrowing ClockGrant) async {
        let leftReached = await waitForAlarm(grant)
        clearAlarm(grant.registers)

        setAlarm(grant.registers)
        let ownReached = await waitForAlarm(grant)
        clearAlarm(grant.registers)
        grant.registers.store(0, at: interruptMaskOffset)

        await grant.console.write(
            leftReached && ownReached
                ? "woke at the alarm its first life left, then at its own, set for the next second"
                : "woke before the count reached its alarm")
    }

    /// Sets the alarm for the counter's next second, and unmasks its interrupt.
    private static func setAlarm(_ registers: borrowing DeviceRegisters) {
        registers.store(alarmBit, at: interruptClearOffset)
        registers.store(registers.load(at: dataOffset) &+ 1, at: matchOffset)
        registers.store(alarmBit, at: interruptMaskOffset)
    }

    /// Clears the alarm's interrupt at the device.
    private static func clearAlarm(_ registers: borrowing DeviceRegisters) {
        registers.store(alarmBit, at: interruptClearOffset)
    }

    /// Waits for the line until the device says its alarm went off; returns whether the count had
    /// then reached the match. A wake for an interrupt served before is waited past.
    private static func waitForAlarm(_ grant: borrowing ClockGrant) async -> Bool {
        repeat {
            do throws(DeviceError) {
                try await grant.interrupt.next()
            } catch {
                return false
            }
        } while grant.registers.load(at: rawStatusOffset) & alarmBit == 0

        return grant.registers.load(at: dataOffset) >= grant.registers.load(at: matchOffset)
    }

    /// Fails a run-time check: the fault that ends the first life.
    private static func faultOnPurpose() {
        preconditionFailure("the clock's first life faults on purpose")
    }
}
