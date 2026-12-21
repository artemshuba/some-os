import Arch
import Support

/// The boxes of programs in the kernel's own constants.
extension HardwareDomain {
    /// Checks the table of the programs the image carries, once, before any box can start one of
    /// them, and panics with what is wrong otherwise: the image was linked wrong.
    ///
    /// - Context: Boot, once the kernel heap is up: the list of programs the table is checked against
    ///   is made there.
    static func verifyBundle() {
        do {
            try BundledProgram.verifyTable()
        } catch {
            panic(error.reason)
        }
    }

    /// A box that runs `program`, which this kernel is to carry, with the program's own word in x0
    /// (`BundledProgram.argument`) unless `argument` gives another. The rest is as in
    /// ``start(_:loading:argument:words:handing:)``.
    static func start(
        _ name: StaticString,
        running program: BundledProgram,
        argument: UInt64? = nil,
        words: BoxArguments? = nil,
        handing capabilities: [Capability?]
    ) -> HardwareDomain {
        start(
            name, loading: .bundled(program), argument: argument ?? program.argument, words: words,
            handing: capabilities)
    }
}
