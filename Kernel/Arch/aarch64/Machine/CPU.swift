import ArchAssembly

/// The processor this code runs on, read through its system registers.
///
/// - Context: Any, at EL1 or higher.
enum CPU {
    /// The exception level this CPU executes at now.
    static var currentExceptionLevel: ExceptionLevel {
        // `arch_current_el` extracts a two-bit field, so every value it returns names a level.
        guard let level = ExceptionLevel(rawValue: arch_current_el()) else {
            preconditionFailure("CurrentEL.EL is a two-bit field")
        }

        return level
    }
}
