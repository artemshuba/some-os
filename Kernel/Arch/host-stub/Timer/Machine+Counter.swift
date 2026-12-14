/// The stub of the counter half of `Machine` (`Kernel/Arch/aarch64/Timer/Machine+Counter.swift`).
extension Machine {
    public static var counterFrequency: UInt64 {
        notHosted()
    }

    public static func readCounter() -> UInt64 {
        notHosted()
    }
}
