extension GICv2 {
    /// The software-generated interrupt register, `GICD_SGIR`: a write sends SGI `SGIINTID`, bits
    /// 3:0, to the CPU interfaces of `CPUTargetList`, bits 23:16, when `TargetListFilter`, bits
    /// 25:24, is 0b00 (Arm IHI 0048B.b, 4.3.15, Table 4-21). `NSATT`, bit 15, stays 0: the signal
    /// is Group 0, as every interrupt the driver uses.
    private struct SoftwareInterrupt: RegisterValue {
        /// Where `CPUTargetList` starts.
        private static let targetListShift: UInt32 = 16

        let rawValue: UInt32

        init(rawValue: UInt32) {
            self.rawValue = rawValue
        }

        /// The write that sends `signal` to the CPU interfaces whose bits `targets` has set, with
        /// `TargetListFilter` 0b00.
        init(sending signal: CoreSignal, to targets: UInt8) {
            rawValue = UInt32(targets) << Self.targetListShift | signal.number
        }
    }

    /// The first of the processor targets registers, `GICD_ITARGETSR0`, read for its byte 0: for
    /// `GICD_ITARGETSR0` to `GICD_ITARGETSR7` each field returns the number of the processor that
    /// reads it, one bit for its CPU interface; a GIC with one processor reads zero (Arm IHI 0048B.b,
    /// 4.3.12, Table 4-16).
    private struct ProcessorTargets: RegisterValue {
        /// The field of interrupt 0, byte 0.
        private static let firstFieldMask: UInt32 = 0xff

        let rawValue: UInt32

        /// The bit of the CPU interface of the core that read the register.
        var readerTargets: UInt8 {
            UInt8(truncatingIfNeeded: rawValue & Self.firstFieldMask)
        }
    }

    /// The offset of `GICD_SGIR` in the Distributor's window (Arm IHI 0048B.b, Table 4-1).
    private static let softwareInterruptOffset: UInt64 = 0xf00

    /// The offset of `GICD_ITARGETSR0` in the Distributor's window (Arm IHI 0048B.b, Table 4-1).
    private static let processorTargetsOffset: UInt64 = 0x800

    /// The calling core's own CPU interface, as a bit of a target list: what another core sends
    /// it a signal with (``send(_:to:)``). Zero on a GIC that serves one processor.
    ///
    /// - Context: Early boot or a core's start.
    public borrowing func thisCoreTargets() -> UInt8 {
        let targets: ReadOnlyRegister<ProcessorTargets> = distributor.readOnlyRegister(
            at: Self.processorTargetsOffset)
        return targets.load().readerTargets
    }

    /// Lets the calling core receive `signal`: gives it the kernel's one priority and enables it, in
    /// the core's own bank. Whether a GIC lets software enable a signal at all, or keeps it always
    /// enabled, is implementation defined (Arm IHI 0048B.b, 4.3.5); the write is harmless either
    /// way.
    ///
    /// - Context: Early boot or a core's start, with interrupts masked.
    public borrowing func enable(_ signal: CoreSignal) {
        enablePrivate(signal.number)
    }

    /// Sends `signal` to the cores whose CPU interfaces `targets` names, each a bit as
    /// ``thisCoreTargets()`` gives it. A core that is not named, or an empty list, gets nothing.
    ///
    /// - Context: Any: one register write, which no core's bank touches.
    public borrowing func send(_ signal: CoreSignal, to targets: UInt8) {
        let softwareInterrupt: WriteOnlyRegister<SoftwareInterrupt> = distributor.writeOnlyRegister(
            at: Self.softwareInterruptOffset)
        softwareInterrupt.store(SoftwareInterrupt(sending: signal, to: targets))
    }

    /// The signal `interrupt` is, or nil when it is not a software-generated interrupt.
    ///
    /// - Context: Interrupt.
    public borrowing func signal(of interrupt: borrowing AcknowledgedInterrupt) -> CoreSignal? {
        CoreSignal(number: interrupt.id.rawValue)
    }
}
