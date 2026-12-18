# someOS Code Style

These conventions cover source layout, naming, documentation and tests.
The formatting section mirrors the maintainer's global `CLAUDE.md`. If they
diverge, apply the global formatting rules and update this guide. Other conventions
are working defaults pending confirmation **(default)**.

## Formatting

- **The formatter decides layout.** `.swift-format` in the repository root: four spaces, 120
  columns, ordered imports, no force unwrap, no `try!`. Run the pinned formatter before committing.
- **Member order in a type.** Enum cases; type aliases; nested types; static properties; stored
  properties; computed properties; initializers and `deinit`; subscripts; methods. Within each
  group: `public`, `internal`, `fileprivate`, `private`; within one access level, static methods
  before instance methods. A struct that relies on its memberwise initializer keeps its stored
  properties in that order, and enum cases keep theirs.
- **Blank lines between members.** One blank line separates members. A run of undocumented one-line
  properties stays together.
- **Function bodies read as paragraphs, one step each.** Declarations open the step that uses them.
  A blank line follows a block that closes on its own line and a run of `guard`s; a blank line
  precedes a comment that opens a step, a multi-line `if`, `for`, `switch` or `do`, and the closing
  `return` of a longer body. No blank line right after an opening brace or before a closing one.
- **Long functions are split into named steps:** private methods, or a small private type. A
  function longer than a screen is too long.

## Where code lives

- **Folders follow the layers** in `READ_FIRST_PROJECT_CONTEXT.md`, then the subsystem: a folder is
  one PascalCase noun (`Memory`, `Scheduler`, `Interrupts`). A file goes where its subsystem is, not
  where the type it extends is.
- **Pure logic is separate from what touches the machine.** An algorithm that needs no hardware
  lives in `Support` and is tested on the host; the code that applies it to hardware is a thin
  adapter beside it.
- **Keep the [architecture index](ARCHITECTURE.md#where-is-x) current.** Each subsystem
  has a row linking its guide and source entry points. Update both with the implementation.
  Keep test procedures in [Testing](TESTING.md) and shared rules in [Invariants](INVARIANTS.md).
- **One type per file, named after the type.** Small types used only by their owner are nested in
  it. A file never starts with a header comment: no file name, no author, no date. What the file is
  for is the doc comment of its type.
- **A file past about 400 lines is split.** Split by composition first: pull a responsibility out
  into its own type with its own state. A `Type+Feature.swift` extension file is for a protocol
  conformance, for an addition that belongs to another layer, or for one cohesive feature that
  needs none of the type's private state. If an extension would force `private` state to become
  `internal`, extract a type instead.

## Inside a file

- Imports first, sorted, only what the file uses.
- Long types mark their sections with `// MARK: - Title`, the title a plain noun phrase from the
  domain (`Tuning`, `Page tables`, `Waking a thread`).
- `private` by default; widen only for a caller that exists. Classes are `final`. A caseless `enum`
  is the namespace for functions and constants that belong to no instance.
- Prefer concrete types. A protocol exists when there are two implementations (the bottom layer's
  machine and hosted ones) or a real seam; a test seam is an injected closure or a small hooks
  struct.
- `case .mapped(let frame)`, not `case let .mapped(frame)`.
- American spelling in identifiers and comments alike.

## Naming

- The Swift API Design Guidelines: clarity at the point of use, argument labels that read as prose
  (`map(_:at:permissions:)`), verbs for actions, nouns for values.
- Types are named after the thing in the domain: `PageFrame`, `AddressSpace`, `RunQueue`. No
  `Manager`, `Helper`, `Util` or `Service`.
- Booleans read as assertions: `isMapped`, `hasWaiters`, `canPreempt`, `masksInterrupts`.
- A hardware name keeps its meaning, not its mnemonic: the Swift name says what the register or bit
  does (`transmitQueueFull`), and the doc comment gives the specification's own name (`UARTFR`,
  `TXFF`) so it can be searched.
- Acronyms are uniformly cased: `uart`, `UART`, `mmu`, `GICDistributor`.
- Tests are named as sentences that state the behaviour:
  `freeingTheLastFrameOfARegionMergesItWithItsNeighbors`.

## Documentation comments

- **Every type, every non-private member and every constant has a `///` comment.** Private members
  get one when their name does not say everything.
- **The first sentence says what the thing is,** in plain words. Then, only where they apply: who
  owns it and how long it lives; units; what happens on failure; the invariant it keeps.
- **Standard callouts,** each only when it carries information:
  - `- Context:` where it may be called from (early boot, thread, interrupt) and what it may not do
    there.
  - `- Safety:` what the caller must guarantee for an unsafe operation to be valid.
  - `- Important:` a hazard the caller would not guess.
- **Hardware facts cite their source** in the comment: document, revision and table or section
  (`Arm DDI 0183G, Table 3-1`).
- Refer to a symbol that exists with double backticks (``` ``PageFrame`` ```), to other code with
  single ones.
- A comment never restates the name. If there is nothing to add, improve the name.

## Comments in bodies

- A full sentence that opens a step and says why, or what would go wrong otherwise. The code says
  what.
- **No history and no bookkeeping in code:** no "previously", "no longer" or "used to"; no dates; no
  milestone, task or plan identifiers; no author or owner attributions; no `TODO` or `FIXME`. Git is
  the changelog, and unfinished work is not landed.

## Constants and quantities

- A constant lives on the type that uses it, as a `private static let` with a doc comment giving its
  unit and the reason for its value. Tuning values sit together under `// MARK: - Tuning`. There is
  no global constants file.
- No magic literal in logic, including small tolerances and shifts. `0` and `1` in their obvious
  roles are fine.
- **Quantities that are easy to confuse are types, not integers:** physical and virtual addresses,
  page counts, byte sizes, durations, interrupt numbers. A raw integer that crosses an interface
  carries its unit in its name (`timeoutNanoseconds`).
- A value that is part of a binary interface (a structure shared with assembly, a trap number, an
  on-disk format) says so in its comment: "Part of the trap interface — never change it."

## Errors and failure

- **Errors are typed:** `throws(MappingError)`, one error enum per subsystem, `Equatable` so tests
  compare it, each case documented with what the caller can do about it.
- **A request that can be refused returns an outcome,** not an error: an enum such as `applied`,
  `unchanged`, `rejected(reason)`, with the guarantee that a rejected request changed nothing.
- **An optional means "absent"** and its comment says what the caller does then.
- **`precondition` is a kernel panic,** so it guards only the kernel's own invariants. Anything that
  comes from outside the kernel core — a domain, a device, the device tree, a file — is validated
  and refused with a typed error; it never traps.
- No force unwrap, no `try!`, no `fatalError`. The kernel stops through its one panic entry point,
  with a message that says what was violated.

## Unsafe code and shared layouts

- Unsafe operations live in a small type whose public surface is safe; the rest of the kernel never
  sees a raw pointer. Pointers are scoped (`withUnsafe…`) wherever the language allows.
- Each unsafe step is opened by a comment that says what makes it valid here.
- **The files that may say `unsafe` are listed** in `Tests/Lint/source-checks.sh`
  (`UNSAFE_FILES`); `make lint` refuses the word in code anywhere else. A new unsafe type is added
  to the list in the same change, with its reason.
- Sizes and offsets come from `MemoryLayout`, and arithmetic on addresses and sizes is checked for
  overflow.
- **A layout shared with assembly, hardware or another domain has one owner file.** Every field is
  documented, new fields are appended and never reordered, and a host test pins the size and every
  offset with `MemoryLayout`. The assembly or C side names that file in a comment.

## Concurrency and context

- What crosses a boundary is an immutable `Sendable` value or a `~Copyable` value that moves.
- A lock's doc comment says what it protects, which contexts take it and its place in the lock
  order. `@unchecked Sendable` is allowed only with a doc comment that states the discipline that
  makes it true.
- A callback's doc comment names the context it is called in.

## Typed domains

Code in `Domains/` and `Tests/Guest/Domains/` is a typed domain's, and follows the rest of this guide; what the kernel
may do by hand, it may not:

- it imports `someOS`, the protocols of `Protocols/` and the libraries of `Libraries/`, and nothing
  else;
- it never says `unsafe`, in any form, and uses no attribute but `@discardableResult`,
  `@inlinable`, `@inline`, `@frozen`, `@Sendable`, `@escaping`, `@autoclosure` and `@available`;
- a global or static constant has a literal value; shared state is an actor's, never a global
  `var`;
- its entry type conforms to `DomainProgram`, and it reaches the kernel only through the
  capabilities it was granted or received;
- what it sends conforms to `Transferable`: a type of its own is plain data (`BitwiseCopyable`),
  and capabilities travel as themselves or in a `Pair`, never inside a type of its own.

`Tools/check-domain.sh` refuses the first three before the compiler runs; the compiler refuses the
rest. A new rule lands with a source in `Tests/Build/Rejected/Domain/` that it refuses.

A library in `Libraries/` is pure logic that a service and its clients share, such as a format on
the disk. It follows the same rules, but imports `_Concurrency` alone, so it holds no capability;
what it needs done it asks of a protocol it declares, such as `StoreMedium`. It has host tests in
`Tests/LibraryTests/<Name>`. What only the kernel uses stays in `Support`.

## Assembly, linker scripts and Makefiles

- A file opens with a comment that says what it is for; these files have no doc comments to carry
  that.
- Every assembly routine states its contract above its label: the exception level it runs at, the
  registers it reads, returns and clobbers, the stack it expects. Constants are named with `.equ`
  and cite their source like Swift constants. Bodies are paragraphs, each opened by a comment.
- The linker script comments every section and every symbol it exports, and says which Swift file
  reads that symbol.
- A Makefile lists its variables first and gives every target a one-line description.
- Public targets and their `make help` comments stay in the root Makefile. The rules or variables
  of one part of the build may move to `mk/<part>.mk`, included once by path where the variables it
  reads are defined. The file's header says what it holds and where it is included, and the root
  header lists it. A rule there lists the file among its prerequisites when a change to it must
  rerun the rule.

## Tests

- Swift Testing only. Suites are structs named `<Subject>Tests`; test functions are sentences.
- **Test folders mirror the source folders**, one test file per subject.
- Shared fixtures and helpers live in one test-support target. A helper needed by a second file
  moves there; it is never copied.
- A test asserts a value, a direction or an identity, with a message that says what the value means.
  "Something changed" is not an assertion.
- Arrange, act and assert are separate paragraphs; a comment states the expected behaviour where the
  name does not.
- A bug fix lands with a test that fails without it.
- **What must not compile is tested with a rejected source:** a file in `Tests/Build/Rejected/`
  whose first line names the error, compiled against the kernel's modules by `make test-fixture`,
  which requires that error. Before adding one, check that the same file with the offending line
  fixed compiles, so it fails for the reason it names.

## What a machine checks

A rule that can be checked by a program is checked by one, and the check lands with the rule:

- the formatter's lint, for layout, imports and banned constructs;
- the bare-metal build, for code above the bottom layer reaching for the host system;
- a boundary test that reads the source tree: which layer imports what, and which identifiers must
  not appear outside the bottom layer;
- layout tests, for every structure shared with assembly or hardware;
- a size check, for files past the limit;
- the domain rules (`Tools/check-domain.sh`), for code in `Domains/`, `Tests/Guest/Domains/`, `Protocols/`
  and `Libraries/`.

## Commits

One imperative English sentence that says what changes for someone using or reading the system; the
body says why when the sentence does not.

## An example

The shape these rules give: `Kernel/Drivers/Serial/PL011.swift`, shortened to the two registers
that sending a byte uses.

```swift
/// The Arm PL011 serial port, transmit side.
///
/// A write waits until the transmit queue has room, so this is for diagnostics, not bulk output.
/// The driver holds the register offsets and bits of the port (Arm DDI 0183G, the PrimeCell UART
/// (PL011) Technical Reference Manual, r1p5) and no address: it is handed its registers as an
/// ``MMIORegion`` and owns them from then on.
///
/// Each register it uses has its own value type, so storing the bits of one register into another
/// does not compile.
///
/// - Context: Any. Takes no lock; the caller serializes writers.
public struct PL011: ~Copyable {
    // MARK: - Register values

    /// What is written to the data register, `UARTDR`: one character for the transmit queue
    /// (Arm DDI 0183G, Table 3-2, bits 7:0 `DATA`).
    private struct Data: RegisterValue {
        let rawValue: UInt32

        init(rawValue: UInt32) {
            self.rawValue = rawValue
        }

        /// The character `byte`, with the register's upper bits clear.
        init(byte: UInt8) {
            self.rawValue = UInt32(byte)
        }
    }

    /// The flag register, `UARTFR`: the state of the queues (Arm DDI 0183G, Table 3-4).
    private struct Flags: OptionSet, RegisterValue {
        /// `UARTFR.TXFF`, bit 5: the transmit queue is full, or with the queues disabled, the
        /// transmit holding register is (Arm DDI 0183G, Table 3-4).
        static let transmitQueueFull = Flags(rawValue: 1 << 5)

        let rawValue: UInt32
    }

    // MARK: - Register layout

    /// The offset of the data register, `UARTDR`, in bytes (Arm DDI 0183G, Table 3-1).
    private static let dataOffset: UInt64 = 0x000

    /// The offset of the flag register, `UARTFR`, in bytes (Arm DDI 0183G, Table 3-1).
    private static let flagsOffset: UInt64 = 0x018

    // MARK: - State

    /// The port's registers, owned for the life of the driver.
    private let registers: MMIORegion

    private var data: Register<Data> {
        registers.register(at: Self.dataOffset)
    }

    private var flags: Register<Flags> {
        registers.register(at: Self.flagsOffset)
    }

    // MARK: - Sending

    /// Sends one byte as it is, waiting while the transmit queue is full.
    ///
    /// - Important: The wait has no bound. A port whose transmit queue never drains hangs the
    ///   caller here.
    /// - Context: Any. Takes no lock; the caller serializes writers.
    public func transmit(_ byte: UInt8) {
        while flags.load().contains(.transmitQueueFull) {
            continue
        }

        data.store(Data(byte: byte))
    }
}
```
