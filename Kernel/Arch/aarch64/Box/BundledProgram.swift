import ArchAssembly
import Support

/// A program the kernel image carries, to run in a box.
///
/// The Makefile builds each from `Programs/` into an ELF executable and links its bytes into the
/// kernel's constants (`Box/bundle.S`). The hosted layer will give files instead; until then this
/// list is every program a box can run.
///
/// Each case's raw value is its program's ID in the inventory (mk/programs.mk), which a host test
/// compares with the cases (BundleListTests). The table has a row for every program, in the order of
/// their IDs, which are its rows: its length is checked against the cases before any program is read.
public enum BundledProgram: UInt64, CaseIterable {
    /// Writes one line and exits with 0: `Programs/first.S`.
    case first = 0

    /// Stores to the kernel's first page, and faults: `Programs/intruder.S`.
    case intruder = 1

    /// Branches to the kernel's first page, and faults: `Programs/hijacker.S`.
    case hijacker = 2

    /// Branches to instructions it copied to its stack, and faults: `Programs/stackrunner.S`.
    case stackrunner = 3

    /// Runs an undefined instruction, and faults: `Programs/undefined.S`.
    case undefined = 4

    /// Asks for what it was not given, and checks each refusal: `Programs/sandbox.S`.
    case sandbox = 5

    /// Branches to itself for ever: `Programs/spinner.S`.
    case spinner = 6

    /// Keeps the word it starts with through three rounds of spinning: `Programs/twin.S`.
    case twin = 7

    /// Writes one line from C, with no library: `Programs/hello.c`.
    case hello = 8

    /// Grows its heap, checks the pages, and is refused more than its budget: `Programs/grower.c`.
    case grower = 9

    /// Has a segment both writable and executable, which the loader refuses: `Programs/writablecode.S`.
    case writablecode = 10

    /// Checks its zeroed data and a page of heap are zero, then dirties them: `Programs/recycler.c`.
    case recycler = 11

    /// Sieves, prints, sorts and copies with the C library: `Programs/standard/primes.c`.
    case primes = 12

    /// Sets the registers it shares with the kernel and checks they stay its own:
    /// `Programs/fpstate.c`.
    case fpstate = 13

    /// Grows its heap past a table line with the last of its budget: `Programs/heapedge.c`.
    case heapedge = 14

    /// Writes to its console for ever, until it waits for room: `Programs/flooder.c`.
    case flooder = 15

    /// Prints the system's name and version from `ProcessInfo` at EL0: `Programs/swift/version.swift`.
    case version = 16

    /// Prints values of several kinds and returns without ending its line: `Programs/swift/printer.swift`.
    case printer = 17

    /// Prints one line longer than its buffer, without ending it: `Programs/swift/longline.swift`.
    case longline = 18

    /// Grows an array, sums it and prints a string made from both: `Programs/swift/statistics.swift`.
    case statistics = 19

    /// Makes and drops objects that come to several budgets: `Programs/swift/objects.swift`.
    case objects = 20

    /// Changes copies of an array and of long strings: `Programs/swift/copies.swift`.
    case copies = 21

    /// Keeps every object it makes until its memory runs out, and faults: `Programs/swift/exhaustion.swift`.
    case exhaustion = 22

    /// Gives a block of memory back twice, and faults: `Programs/swift/doublefree.swift`.
    case doublefree = 23

    /// Prints what `ProcessInfo` says about the system and how its versions compare:
    /// `Programs/swift/identity.swift`.
    case identity = 24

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
