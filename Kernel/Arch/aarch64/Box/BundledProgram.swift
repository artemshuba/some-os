import ArchAssembly
import Support

/// A program the kernel image carries, to run in a box.
///
/// The Makefile builds each from `Programs/` and links its bytes into the kernel's constants
/// (`Box/bundle.S`). The hosted layer will give files instead; until then this list is every program
/// a box can run.
public enum BundledProgram: UInt64 {
    /// Writes one line and exits with 0: `Programs/first.S`.
    case first

    private static let tableMismatchReason: StaticString = "the bundle's table does not match its programs"

    /// The program's bytes, in the kernel's constants, read-only.
    public var bytes: MappedBytes {
        precondition(rawValue < arch_bundle_program_count(), Self.tableMismatchReason)

        let start = arch_bundle_program_start(rawValue)
        let end = start + arch_bundle_program_size(rawValue)
        return MappedBytes(addresses: PhysicalAddress(start)..<PhysicalAddress(end))
    }
}
