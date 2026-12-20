import ArchAssembly
import Support

/// A program the kernel image carries, to run in a box.
///
/// The build makes each from its source, a command in `Commands/` or a test program in
/// `Tests/Guest/Programs/`, into an ELF executable and links its bytes into the kernel's constants
/// (`Box/bundle.S`). The hosted layer will give files instead; until then this
/// list is every program a box can run.
///
/// Each case's raw value is its program's ID in the inventory (mk/programs.mk), which a host test
/// compares with the cases (BundleListTests). The bundle's table has a row for each program the image
/// carries, which names it by its ID (`include/BundleTable.h`); the boot checks the table once
/// (``verifyTable()``) before any program is started, and a program is found by its ID.
public enum BundledProgram: UInt64, CaseIterable {
    /// Writes one line and exits with 0: `Tests/Guest/Programs/Runtime/first.S`.
    case first = 0

    /// Stores to the kernel's first page, and faults: `Tests/Guest/Programs/Isolation/intruder.S`.
    case intruder = 1

    /// Branches to the kernel's first page, and faults: `Tests/Guest/Programs/Isolation/hijacker.S`.
    case hijacker = 2

    /// Branches to instructions it copied to its stack, and faults: `Tests/Guest/Programs/Isolation/stackrunner.S`.
    case stackrunner = 3

    /// Runs an undefined instruction, and faults: `Tests/Guest/Programs/Isolation/undefined.S`.
    case undefined = 4

    /// Asks for what it was not given, and checks each refusal: `Tests/Guest/Programs/Isolation/sandbox.S`.
    case sandbox = 5

    /// Branches to itself for ever: `Tests/Guest/Programs/Scheduling/spinner.S`.
    case spinner = 6

    /// Keeps the word it starts with through three rounds of spinning: `Tests/Guest/Programs/Scheduling/twin.S`.
    case twin = 7

    /// Writes one line from C, with no library: `Tests/Guest/Programs/Runtime/hello.c`.
    case hello = 8

    /// Grows its heap, checks the pages, and is refused more than its budget: `Tests/Guest/Programs/Memory/grower.c`.
    case grower = 9

    /// Has a segment both writable and executable, which the loader refuses:
    /// `Tests/Guest/Programs/Isolation/writablecode.S`.
    case writablecode = 10

    /// Checks its zeroed data and a page of heap are zero, then dirties them: `Tests/Guest/Programs/Memory/recycler.c`.
    case recycler = 11

    /// Sieves, prints, sorts and copies with the C library: `Tests/Guest/Programs/Runtime/primes.c`.
    case primes = 12

    /// Sets the registers it shares with the kernel and checks they stay its own:
    /// `Tests/Guest/Programs/Scheduling/fpstate.c`.
    case fpstate = 13

    /// Grows its heap past a table line with the last of its budget: `Tests/Guest/Programs/Memory/heapedge.c`.
    case heapedge = 14

    /// Writes to its console for ever, until it waits for room: `Tests/Guest/Programs/Scheduling/flooder.c`.
    case flooder = 15

    /// Prints the system's name and version from `ProcessInfo` at EL0: `Commands/Version/Version.swift`.
    case version = 16

    /// Prints values of several kinds and returns without ending its line:
    /// `Tests/Guest/Programs/Runtime/printer.swift`.
    case printer = 17

    /// Prints one line longer than its buffer, without ending it: `Tests/Guest/Programs/Runtime/longline.swift`.
    case longline = 18

    /// Grows an array, sums it and prints a string made from both: `Tests/Guest/Programs/Runtime/statistics.swift`.
    case statistics = 19

    /// Makes and drops objects that come to several budgets: `Tests/Guest/Programs/Runtime/objects.swift`.
    case objects = 20

    /// Changes copies of an array and of long strings: `Tests/Guest/Programs/Runtime/copies.swift`.
    case copies = 21

    /// Keeps every object it makes until its memory runs out, and faults:
    /// `Tests/Guest/Programs/Runtime/exhaustion.swift`.
    case exhaustion = 22

    /// Gives a block of memory back twice, and faults: `Tests/Guest/Programs/Runtime/doublefree.swift`.
    case doublefree = 23

    /// Prints what `ProcessInfo` says about the system and how its versions compare:
    /// `Tests/Guest/Programs/Runtime/identity.swift`.
    case identity = 24

    /// Greets the person it is given or asks for: `Commands/Greet/Greet.swift`.
    case greet = 25

    /// Prints the words it was started with: `Tests/Guest/Programs/Runtime/arguments.swift`.
    case arguments = 26

    /// Checks the registers and the record its words come in: `Tests/Guest/Programs/Runtime/vector.S`.
    case vector = 27

    /// Reads its input and says what it got: `Tests/Guest/Programs/Runtime/reader.swift`.
    case reader = 28

    /// Checks what the `read` call takes and refuses: `Tests/Guest/Programs/Runtime/taker.S`.
    case taker = 29

    /// Writes to a pipe, reads from one, or holds an end: `Tests/Guest/Programs/Runtime/pipeend.c`.
    case pipeend = 30

    /// Prints how many lines its input has: `Commands/Count/Count.swift`.
    case count = 31

    /// The word the program starts with in x0 when its parent gives none.
    ///
    /// The programs that test the kernel's protection get the address of the kernel's first page,
    /// which only the bottom layer knows; the rest get zero.
    public var argument: UInt64 {
        switch self {
        case .intruder, .hijacker, .sandbox: MemoryMap.kernelImage.lowerBound.rawValue
        case .first, .stackrunner, .undefined, .spinner, .twin, .hello, .grower, .writablecode, .recycler, .primes,
            .fpstate, .heapedge, .flooder, .version, .printer, .longline, .statistics, .objects, .copies,
            .exhaustion, .doublefree, .identity, .greet, .arguments, .vector, .reader, .taker, .pipeend,
            .count:
            0
        }
    }

    /// The program's bytes, in the kernel's constants, read-only; `nil` when this image does not
    /// carry the program. Read only after ``verifyTable()``.
    public var bytes: MappedBytes? {
        let rowCount = arch_bundle_program_count()

        guard let row = BundleTable.row(of: rawValue, rowCount: rowCount, idOfRow: arch_bundle_program_id) else {
            return nil
        }

        let start = arch_bundle_program_start(row)
        let end = start + arch_bundle_program_size(row)
        return MappedBytes(addresses: PhysicalAddress(start)..<PhysicalAddress(end))
    }

    /// Checks the bundle's table as linked into the image: a row for each program it carries, each
    /// naming one of the cases, no two the same one.
    ///
    /// - Throws: ``BundleTableError``, when the image was linked wrong.
    public static func verifyTable() throws(BundleTableError) {
        try BundleTable.verify(
            rowCount: arch_bundle_program_count(), knownIDs: allCases.lazy.map { $0.rawValue },
            idOfRow: arch_bundle_program_id)
    }
}
