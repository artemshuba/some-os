import ArchAssembly

extension Machine {
    /// The bits of `CNTFRQ_EL0` that hold the frequency in Hz, `ClockFreq`, bits 31:0; bits 63:32
    /// are RES0 (Arm DDI 0487 M.d, D24.10.1).
    private static let frequencyMask: UInt64 = 0xffff_ffff

    /// How many times a second the system counter advances, as the firmware programmed it:
    /// 62 500 000 on QEMU's `virt` machine (observed). It does not change after boot.
    ///
    /// - Context: Any.
    public static var counterFrequency: UInt64 {
        arch_counter_frequency() & frequencyMask
    }

    /// The system counter now: the virtual count, which rises ``counterFrequency`` times a second,
    /// never goes back and does not wrap for centuries. Read after every instruction before the
    /// call.
    ///
    /// - Context: Any.
    public static func readCounter() -> UInt64 {
        arch_virtual_count()
    }
}
