import Support

/// The stub of `BundledProgram` (`Kernel/Arch/aarch64/Box/BundledProgram.swift`): its public interface, which
/// runs nothing. The check of the hosted seam builds against it; see that file for what each
/// member means.
///
/// Its cases and their raw values, the programs' IDs, repeat the bundle's, as the modules above name them.
public enum BundledProgram: UInt64, CaseIterable {
    case first = 0
    case intruder = 1
    case hijacker = 2
    case stackrunner = 3
    case undefined = 4
    case sandbox = 5
    case spinner = 6
    case twin = 7
    case hello = 8
    case grower = 9
    case writablecode = 10
    case recycler = 11
    case primes = 12
    case fpstate = 13
    case heapedge = 14
    case flooder = 15
    case version = 16
    case printer = 17
    case longline = 18
    case statistics = 19
    case objects = 20
    case copies = 21
    case exhaustion = 22
    case doublefree = 23
    case identity = 24
    case greet = 25
    case arguments = 26
    case vector = 27
    case reader = 28
    case taker = 29
    case pipeend = 30
    case count = 31

    public var argument: UInt64 {
        notHosted()
    }

    public var bytes: MappedBytes? {
        notHosted()
    }

    public static func verifyTable() throws(BundleTableError) {
        notHosted()
    }
}
