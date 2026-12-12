import ArchAssembly

/// The processor this code runs on, read through its system registers.
///
/// - Context: Any, at EL1 or higher.
enum CPU {
    /// The exception level this CPU executes at now.
    static var currentExceptionLevel: ExceptionLevel {
        // `arch_current_el` extracts `CurrentEL.EL`, a two-bit field whose four values are the four
        // levels (Arm DDI 0487 M.d, C5.2.2), so every value it returns names a level.
        guard let level = ExceptionLevel(rawValue: arch_current_el()) else {
            preconditionFailure("CurrentEL.EL is a two-bit field")
        }

        return level
    }
}
