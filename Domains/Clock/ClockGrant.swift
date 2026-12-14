import SwiftOS

/// What the clock is started with: its console, and the real-time clock's registers and interrupt
/// line.
public struct ClockGrant: ~Copyable, Sendable {
    /// The clock's console.
    public let console: Console

    /// The PL031's registers.
    public let registers: DeviceRegisters

    /// The PL031's interrupt line.
    public let interrupt: DeviceInterrupt

    public init(console: consuming Console, registers: consuming DeviceRegisters, interrupt: consuming DeviceInterrupt)
    {
        self.console = console
        self.registers = registers
        self.interrupt = interrupt
    }
}
