import Support

/// The stub of `BundledProgram` (`Kernel/Arch/aarch64/Box/BundledProgram.swift`): its public interface, which
/// runs nothing. The check of the hosted seam builds against it; see that file for what each
/// member means.
///
/// Its cases repeat the bundle's, as the modules above name them; their order means nothing here.
public enum BundledProgram: UInt64, CaseIterable {
    case first
    case intruder
    case hijacker
    case stackrunner
    case undefined
    case sandbox
    case spinner
    case twin
    case hello
    case grower
    case writablecode
    case recycler
    case primes
    case fpstate
    case heapedge
    case flooder
    case version
    case printer
    case longline
    case statistics
    case objects
    case copies
    case exhaustion
    case doublefree
    case identity

    public var argument: UInt64 {
        notHosted()
    }

    public var bytes: MappedBytes {
        notHosted()
    }
}
