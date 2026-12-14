/// A core's number among the cores the kernel runs on, from zero up to ``limit``.
///
/// Each core's own state (its fault stack, its tick count, whether it is handling an exception)
/// is kept apart by this number. The bottom layer says which core has which number; the rest of
/// the kernel never sees how a machine names its cores.
public struct CoreIndex: Equatable, Sendable {
    /// How many cores the kernel takes: eight, the most a GICv2 serves (Arm IHI 0048B.b, 2.1), and
    /// the count of a ``PerCore`` array, whose type states it.
    ///
    /// `MAX_CORES` in `Kernel/Arch/aarch64/include/CPUState.h` and in
    /// `Kernel/Arch/aarch64/Boot/kernel.ld` repeat it for the assembly and the linker; `make lint`
    /// checks that they agree with `PerCore`.
    public static var limit: Int { PerCore<UInt8>.count }

    /// The number, below ``limit``.
    public let rawValue: Int

    /// The bit of this core in a mask of cores, such as a set of cores handling an exception.
    public var bit: UInt8 {
        1 << UInt8(rawValue)
    }

    /// The core numbered `rawValue`, or nil when the number is negative or not below ``limit``.
    public init?(rawValue: Int) {
        guard rawValue >= 0, rawValue < Self.limit else {
            return nil
        }

        self.rawValue = rawValue
    }
}
