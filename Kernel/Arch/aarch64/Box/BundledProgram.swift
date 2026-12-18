import ArchAssembly
import Support

/// A program the kernel image carries, to run in a box.
///
/// The Makefile builds each from `Programs/` into an ELF executable and links its bytes into the
/// kernel's constants (`Box/bundle.S`). The hosted layer will give files instead; until then this
/// list is every program a box can run.
///
/// The cases are BUNDLED_PROGRAMS (mk/programs.mk), in its order, which the bundle's table follows: a
/// host test compares the two lists (BundleListTests), and the table's length is checked against
/// the cases before any program is read.
public enum BundledProgram: UInt64, CaseIterable {
    /// Writes one line and exits with 0: `Programs/first.S`.
    case first

    /// Stores to the kernel's first page, and faults: `Programs/intruder.S`.
    case intruder

    /// Branches to the kernel's first page, and faults: `Programs/hijacker.S`.
    case hijacker

    /// Branches to instructions it copied to its stack, and faults: `Programs/stackrunner.S`.
    case stackrunner

    /// Runs an undefined instruction, and faults: `Programs/undefined.S`.
    case undefined

    /// Asks for what it was not given, and checks each refusal: `Programs/sandbox.S`.
    case sandbox

    /// Branches to itself for ever: `Programs/spinner.S`.
    case spinner

    /// Keeps the word it starts with through three rounds of spinning: `Programs/twin.S`.
    case twin

    /// Writes one line from C, with no library: `Programs/hello.c`.
    case hello

    /// Grows its heap, checks the pages, and is refused more than its budget: `Programs/grower.c`.
    case grower

    /// Has a segment both writable and executable, which the loader refuses: `Programs/writablecode.S`.
    case writablecode

    /// Checks its zeroed data and a page of heap are zero, then dirties them: `Programs/recycler.c`.
    case recycler

    /// Sieves, prints, sorts and copies with the C library: `Programs/standard/primes.c`.
    case primes

    /// Sets the registers it shares with the kernel and checks they stay its own:
    /// `Programs/fpstate.c`.
    case fpstate

    /// Grows its heap past a table line with the last of its budget: `Programs/heapedge.c`.
    case heapedge

    /// Writes to its console for ever, until it waits for room: `Programs/flooder.c`.
    case flooder

    /// Prints the system's name and version from `ProcessInfo` at EL0: `Programs/swift/version.swift`.
    case version

    /// Prints values of several kinds and returns without ending its line: `Programs/swift/printer.swift`.
    case printer

    /// Prints one line longer than its buffer, without ending it: `Programs/swift/longline.swift`.
    case longline

    /// Grows an array, sums it and prints a string made from both: `Programs/swift/statistics.swift`.
    case statistics

    /// Makes and drops objects that come to several budgets: `Programs/swift/objects.swift`.
    case objects

    /// Changes copies of an array and of long strings: `Programs/swift/copies.swift`.
    case copies

    /// Keeps every object it makes until its memory runs out, and faults: `Programs/swift/exhaustion.swift`.
    case exhaustion

    /// Gives a block of memory back twice, and faults: `Programs/swift/doublefree.swift`.
    case doublefree

    /// Prints what `ProcessInfo` says about the system and how its versions compare:
    /// `Programs/swift/identity.swift`.
    case identity

    private static let tableMismatchReason: StaticString = "the bundle's table does not match its programs"

    /// The word the program starts with in x0 when its parent gives none.
    ///
    /// The programs that test the kernel's protection get the address of the kernel's first page,
    /// which only the bottom layer knows; the rest get zero.
    public var argument: UInt64 {
        switch self {
        case .intruder, .hijacker, .sandbox: MemoryMap.kernelImage.lowerBound.rawValue
        case .first, .stackrunner, .undefined, .spinner, .twin, .hello, .grower, .writablecode, .recycler, .primes,
            .fpstate, .heapedge, .flooder, .version, .printer, .longline, .statistics, .objects, .copies,
            .exhaustion, .doublefree, .identity:
            0
        }
    }

    /// The program's bytes, in the kernel's constants, read-only.
    public var bytes: MappedBytes {
        precondition(arch_bundle_program_count() == UInt64(Self.allCases.count), Self.tableMismatchReason)

        let start = arch_bundle_program_start(rawValue)
        let end = start + arch_bundle_program_size(rawValue)
        return MappedBytes(addresses: PhysicalAddress(start)..<PhysicalAddress(end))
    }
}
