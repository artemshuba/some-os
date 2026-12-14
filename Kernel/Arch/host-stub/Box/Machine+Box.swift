/// The stub of the box half of `Machine` (`Kernel/Arch/aarch64/Box/Machine+Box.swift`).
extension Machine {
    public static func runBox(_ space: borrowing BoxAddressSpace, from registers: BoxRegisters) -> BoxStop {
        notHosted()
    }
}
