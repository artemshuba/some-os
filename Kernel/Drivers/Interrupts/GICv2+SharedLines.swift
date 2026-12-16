extension GICv2 {
    /// One of the registers that hold a bit per interrupt: `GICD_ISENABLERn`, `GICD_ICENABLERn` and
    /// `GICD_ICPENDRn`. A 1 written to bit `m` acts on interrupt `32n + m` and a 0 has no effect; a
    /// read of `GICD_ISENABLERn` says which are enabled (Arm IHI 0048B.b, 4.3.5, 4.3.6 and 4.3.8).
    private struct InterruptBits: RegisterValue {
        let rawValue: UInt32

        init(rawValue: UInt32) {
            self.rawValue = rawValue
        }

        /// The value with the bit of interrupt `id` alone set.
        init(of id: UInt32) {
            rawValue = 1 << (id % GICv2.enableBitsPerRegister)
        }

        /// Whether the bit of interrupt `id` is set.
        func contains(_ id: UInt32) -> Bool {
            rawValue & Self(of: id).rawValue != 0
        }
    }

    /// One of the interrupt configuration registers, `GICD_ICFGRn`: a 2-bit field per interrupt,
    /// field 0 in bits 1:0, whose high bit is 0 for a level-sensitive interrupt and 1 for an
    /// edge-triggered one; the low bit is reserved and kept as read (Arm IHI 0048B.b, 4.3.13,
    /// Table 4-18).
    private struct Configurations: RegisterValue {
        /// The width of one field in bits.
        private static let fieldBitWidth: UInt32 = 2

        /// The edge bit, `Int_config[1]`, at field 0.
        private static let edgeBit: UInt32 = 1 << 1

        let rawValue: UInt32

        /// The same fields, with interrupt `id`'s set to `trigger`.
        func setting(_ trigger: InterruptTrigger, of id: UInt32) -> Configurations {
            let bit = Self.edgeBit << (id % GICv2.configurationsPerRegister * Self.fieldBitWidth)

            switch trigger {
            case .level: return Configurations(rawValue: rawValue & ~bit)
            case .edge: return Configurations(rawValue: rawValue | bit)
            }
        }
    }

    /// One of the processor targets registers, `GICD_ITARGETSRn`: a byte per interrupt, byte offset
    /// 0 in bits 7:0, a bit per CPU interface; writable for a shared interrupt (Arm IHI 0048B.b,
    /// 4.3.12, Table 4-16 and Table 4-17).
    private struct TargetLists: RegisterValue {
        /// The width of one field in bits.
        private static let fieldBitWidth: UInt32 = 8

        /// The bits of one field, at byte offset 0.
        private static let fieldMask: UInt32 = 0xff

        let rawValue: UInt32

        /// The same lists, with interrupt `id`'s set to `targets`.
        func setting(_ targets: UInt8, of id: UInt32) -> TargetLists {
            let shift = id % GICv2.targetListsPerRegister * Self.fieldBitWidth
            let others = rawValue & ~(Self.fieldMask << shift)
            return TargetLists(rawValue: others | UInt32(targets) << shift)
        }
    }

    /// The offset of `GICD_ITARGETSR0` in the Distributor's window (Arm IHI 0048B.b, Table 4-1).
    /// Internal for the signals between cores, which read its first byte.
    static let processorTargetsOffset: UInt64 = 0x800

    /// The offset of `GICD_ICENABLER0` (Arm IHI 0048B.b, Table 4-1).
    private static let clearEnableOffset: UInt64 = 0x180

    /// The offset of `GICD_ICPENDR0` (Arm IHI 0048B.b, Table 4-1).
    private static let clearPendingOffset: UInt64 = 0x280

    /// The offset of `GICD_ICFGR0` (Arm IHI 0048B.b, Table 4-1).
    private static let configurationsOffset: UInt64 = 0xc00

    /// How many interrupts one `GICD_ICFGRn` covers, two bits each (Arm IHI 0048B.b, 4.3.13).
    private static let configurationsPerRegister: UInt32 = 16

    /// How many interrupts one `GICD_ITARGETSRn` covers, one byte each (Arm IHI 0048B.b, 4.3.12).
    private static let targetListsPerRegister: UInt32 = 4

    private static let notSharedReason: StaticString = "a private interrupt was handled as a shared one"

    /// Routes the shared `line` to the CPU interfaces `targets` names, each a bit as
    /// ``thisCoreTargets()`` gives it, and leaves it disabled: disables it, clears a pending state
    /// it had, gives it its trigger and the kernel's one priority, then its targets. It is enabled
    /// only by ``enableShared(_:)``.
    ///
    /// The trigger is written while the line is disabled, as the specification asks (Arm IHI
    /// 0048B.b, 4.3.13). The Distributor's registers for shared interrupts are not banked, so any
    /// core may call this, and every core sees the result.
    ///
    /// - Throws: ``DiscoveryError/unsupportedInterruptSpecifier`` for a private interrupt, before
    ///   anything is written.
    /// - Context: Thread, under the kernel lock, which serializes the reads and writes back.
    public borrowing func configureShared(_ line: borrowing InterruptLine, targets: UInt8) throws(DiscoveryError) {
        let id = line.id.rawValue

        guard id >= Self.firstSharedPeripheralID else {
            throw .unsupportedInterruptSpecifier
        }

        disableShared(id)
        bitRegister(at: Self.clearPendingOffset, of: id).store(InterruptBits(of: id))

        let configurations: Register<Configurations> = distributor.register(
            at: Self.distributorOffset(
                of: id, from: Self.configurationsOffset, fieldsPerRegister: Self.configurationsPerRegister))
        configurations.store(configurations.load().setting(line.trigger, of: id))
        setPriority(of: id)

        let targetLists: Register<TargetLists> = distributor.register(
            at: Self.distributorOffset(
                of: id, from: Self.processorTargetsOffset, fieldsPerRegister: Self.targetListsPerRegister))
        targetLists.store(targetLists.load().setting(targets, of: id))
    }

    /// Enables the shared `line`, routed before by ``configureShared(_:targets:)``. An interrupt that
    /// became pending while it was disabled is forwarded now (Arm IHI 0048B.b, 4.3.6).
    ///
    /// - Context: Thread: one register write.
    public borrowing func enableShared(_ line: borrowing InterruptLine) {
        precondition(line.id.rawValue >= Self.firstSharedPeripheralID, Self.notSharedReason)
        setEnabled(line.id.rawValue)
    }

    /// Disables the shared `line`: it is no longer forwarded, though it may still become pending
    /// (Arm IHI 0048B.b, 4.3.6).
    ///
    /// - Context: Thread: one register write.
    public borrowing func disableShared(_ line: borrowing InterruptLine) {
        disableShared(line.id.rawValue)
    }

    /// Disables the shared line `interrupt` came from, before it is completed: a level-sensitive
    /// line whose device still asserts it is then not taken again until it is enabled.
    ///
    /// - Context: Interrupt: one register write.
    public borrowing func disableShared(_ interrupt: borrowing AcknowledgedInterrupt) {
        disableShared(interrupt.id.rawValue)
    }

    /// Whether the shared `line` is enabled, as `GICD_ISENABLERn` reads (Arm IHI 0048B.b, 4.3.5).
    ///
    /// - Context: Thread.
    public borrowing func isEnabled(_ line: borrowing InterruptLine) -> Bool {
        let id = line.id.rawValue
        return bitRegister(at: Self.setEnableOffset, of: id).load().contains(id)
    }

    #if EFI_KERNEL
        /// Quiesce inherited PPIs and SPIs before enabling the timer. GICD_TYPER.ITLinesNumber
        /// counts 32-line banks minus one (Arm IHI 0048B.b §§4.3.2, 4.3.6, 4.3.8).
        func clearFirmwareLines() {
            let typeOffset: UInt64 = 0x004
            let lastBankMask: UInt32 = 0x1f
            let type: ReadOnlyRegister<InterruptBits> = distributor.readOnlyRegister(at: typeOffset)
            let lastBank = type.load().rawValue & lastBankMask
            for bank in 0...lastBank {
                let id = bank * Self.enableBitsPerRegister
                // Leave software interrupts alone. IDs 1020–1023 are special.
                let bits: UInt32 = bank == 0 ? 0xffff_0000 : (bank == lastBankMask ? 0x0fff_ffff : UInt32.max)
                bitRegister(at: Self.clearEnableOffset, of: id).store(InterruptBits(rawValue: bits))
                bitRegister(at: Self.clearPendingOffset, of: id).store(InterruptBits(rawValue: bits))
            }
        }
    #endif

    /// Disables the shared interrupt `id`, with one write of its bit to `GICD_ICENABLERn`.
    private borrowing func disableShared(_ id: UInt32) {
        precondition(id >= Self.firstSharedPeripheralID, Self.notSharedReason)
        bitRegister(at: Self.clearEnableOffset, of: id).store(InterruptBits(of: id))
    }

    /// The register of the bank at `bankOffset`, a bit per interrupt, that holds interrupt `id`'s.
    private borrowing func bitRegister(at bankOffset: UInt64, of id: UInt32) -> Register<InterruptBits> {
        distributor.register(
            at: Self.distributorOffset(of: id, from: bankOffset, fieldsPerRegister: Self.enableBitsPerRegister))
    }
}
