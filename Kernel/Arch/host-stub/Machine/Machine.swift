import Support

/// The stub of `Machine` (`Kernel/Arch/aarch64/Machine/Machine.swift`): its public interface, which
/// runs nothing. The check of the hosted seam builds against it; see that file for what each
/// member means.
public enum Machine {
    public static func verifyStartState() throws(StartStateError) {
        notHosted()
    }

    public static func writeDescription<Sink: ByteSink & ~Copyable>(to sink: inout Sink) {
        notHosted()
    }

    public static func writeTranslation<Sink: ByteSink & ~Copyable>(to sink: inout Sink) {
        notHosted()
    }

    public static func powerOff() -> Never {
        notHosted()
    }

    public static func halt() -> Never {
        notHosted()
    }

    public static func fault(vector: UInt64) -> Fault {
        notHosted()
    }

    public static var interruptsAreMasked: Bool {
        notHosted()
    }

    public static func maskInterrupts() {
        notHosted()
    }

    public static func unmaskInterrupts() {
        notHosted()
    }

    public static func waitForInterrupt() {
        notHosted()
    }

    public static func pauseWhileSpinning() {
        notHosted()
    }

    #if SELFTEST_DELIBERATE_FAULT
        public static func faultOnPurpose(_ fault: DeliberateFault) -> Never {
            notHosted()
        }
    #endif

    public static func deviceTreeBlob() -> DeviceTreeBlob {
        notHosted()
    }

    public static func adoptFirmware<Source: ByteSource>(
        describedBy tree: DeviceTree<Source>
    ) throws(FirmwareError) {
        notHosted()
    }
}
