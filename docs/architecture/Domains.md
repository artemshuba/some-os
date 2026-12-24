# Execution domains and capabilities

[Architecture](../ARCHITECTURE.md) · [Invariants](../INVARIANTS.md) · [Testing](../TESTING.md)

A domain owns a set of resources and has a defined endpoint for execution. The
kernel treats a handle held by an EL0 program and a typed Swift capability as
two ways to identify a right. Their enforcement mechanisms differ.

- [Hardware domains](#hardware-domains) — ELF loading, private mappings, handles and calls.
- [Typed domains](#typed-domains) — module rules, arenas and execution.
- [Failure and recovery](#failure-and-recovery) — containment, preemption and supervision.
- [Communication](#communication) — slots, channels, cancellation and console writers.

Read [the box implementation](../../Kernel/Arch/aarch64/Box/),
[TypedDomain.swift](../../Kernel/Core/Domains/TypedDomain.swift) and
[the domain-facing API](../../Kernel/someOS/).

## Interactive Shell

[Shell](../../Domains/Services/Shell/Shell.swift) runs in its own typed domain at EL1.
It imports [ShellSyntax](../../Libraries/ShellSyntax/), [ShellSession](../../Protocols/ShellSession/)
and someOS. Its only grant is a receiver and a sender. It has no console, program
table or device. A life edits up to 80 printable ASCII bytes, discarding an overlong
line through its terminator. Only submitted lines reach the exact byte parser.

The one-slot inbox holds one 64-byte batch or one effect result. The 16-slot outbox
carries readiness, output, effect requests and batch boundaries. The boot thread
drains it during a batch, including when a long paste fills the outbox. Shell
suspends at each effect until the result arrives. An idle Shell awaits input.
A positive shutdown reply ends admission and discards any remaining input.

[ShellEndpoint](../../System/Sessions/ShellEndpoint.swift) checks a fresh sender for
each life. The session rejects queued messages after sender loss. The supervisor
can stop a child even when its reader is blocked. Only the reader joins it before
serving another grant. Every restart uses the same supervisor and a new pair of
channels. A fault after readiness gets up to three restarts in 100 ticks. A
fourth fault in that window, a permanent exit or a missed ready deadline ends
admission. The boot thread stops input and recovery before joining Shell. It
keeps serial available while the optional branches unwind.

To add a service, register its module in `mk/modules.mk`, define the smallest
grant its work requires and construct the grant in its owning profile. Bind
permissions to the receiving endpoint independently of the parser. Retain the
owner before waiting for readiness. Test startup refusal, a blocked peer and
stop with resource accounting in the separate session composition.

## Foreground applications

The interactive profile grants summary, each launch target and power-off independently.
The interpreter sends the words of a command, or of up to four joined by bars, in a value of fixed size,
[ShellLaunch](../../Protocols/ShellSession/ShellLaunch.swift), and
[ShellRights](../../System/Sessions/ShellRights.swift) decides on it before anything is
allocated for a child. `version`, `greet` and `count` are in the catalog of both the console and the
[desktop's terminal window](Graphics.md). The console may launch all three. The window lists
`greet` and `count` and refuses them, because it has no input to give a program. The isolated
[session tests](../../Tests/UEFI/ShellChecks.swift) grant other programs to specific
lives so a failing, reading or blocked child exercises the same start and drain path.
A consuming finish on the noncopyable foreground program gives the boot thread one join
even if the supervisor signals stop.

1. The build compiles [version.swift](../../Commands/Version/Version.swift) as Embedded Swift
   with the [Swift application runtime](#swift-application-runtime), whose `ProcessInfo` reads
   [SystemIdentity](../../Kernel/someOS/SystemIdentity.swift). The linker makes a standalone ELF
   of it. The same build supplies the identity to the boot banner and the executable.
2. [ForegroundProgram](../../System/Sessions/ForegroundProgram.swift) keeps the console for a
   launch. Its [ProgramGroup](../../System/Sessions/ProgramGroup.swift) starts a new
   [hardware domain](#hardware-domains) for every invocation, with the words of its command
   line. A single command is a group of one. The group starts its boxes, the last one
   first and without giving way, stops them all if one gets no thread, and joins each exactly
   once. It knows nothing of the console. The end of the shell's life stops every box of the
   group in front. The console's side grants a console writer for output at handle 1, another
   for diagnostics at handle 2 and, to a program whose catalog entry says that it reads, the console's input at
   handle 3. The program prints through the standard library and exits with a status of its
   own, or with 1 instead of 0 when any of its output or input was lost. A program at a
   [pipe](#hardware-domains) that lost its reader exits with 141.
3. The boot thread drains both bounded [console channels](../../Kernel/Core/Domains/ConsoleChannel.swift)
   before joining the child. This lets a writer blocked on a full buffer resume.
   The foreground reader omits diagnostic prefixes and terminates an unfinished
   line. [BootSession](../../System/Sessions/BootSession.swift) sends the text to serial
   and the graphical terminal. Once the child has exited and its resources have
   been returned, the session reports any failure and Shell requests the next prompt.

The shell runs one launch at a time: a single command, or several
[joined by bars](#commands-joined-by-bars). The images of the shipped programs live in the read-only
bundle. Others come from a [data disk](#installed-programs).

### Installed programs

A program on the [data disk](Storage.md#installing-programs) runs in a box like a shipped one: the same
loader, the same handles, the same checks. Three parts take part, and none can do another's work:

| Part | What it holds | What it decides |
| --- | --- | --- |
| [Programs](../../Domains/Services/Programs/), a typed domain | A read-only right to one collection of the store, and an allowance of pages | Whether the bytes on the disk are the ones listed |
| [ShellRights](../../System/Sessions/ShellRights.swift), in the session | The profile's `launchesInstalled` | Whether this session may run what is installed. The console's may, the desktop's window may not |
| [HardwareDomain](../../Kernel/Core/Domains/HardwareDomain.swift), in the kernel | The pages of the image | Whether they are a program a box can load |

Installing a program thus gives nobody a right to run it. The store right finds it, the profile permits it.

1. The session looks each name of a request up in its own catalog first. A shipped command always wins. A program
   installed under its name shows as `(installed, hidden)` in `help` and is never started.
2. For the other names it asks the programs domain over [ProgramLibrary](../../Protocols/ProgramLibrary/).
   [InstalledLaunch](../../System/Sessions/InstalledLaunch.swift) then decides on the whole request, with the rules
   of the table below.
3. It fetches the image of every installed stage, and has the kernel check it, before the first box is made. If one
   is missing or is no program, nothing of the line starts. The programs domain reads the list and the image from one snapshot of the store. An image
   whose listed size is above 256 KiB, the page frames of a box, is refused before a byte is read. After
   reading, the size and the SHA-256 must be the listed ones.
4. The image's pages move to the session and from there to the kernel, uncopied. The kernel reads their headers as
   it reads a bundled ELF file's, once: a [StagedImage](../../Kernel/Core/Domains/StagedImage.swift) exists only of a
   file a box can run. It copies the segments into the box and gives the pages back before the program runs.

Memory for the boxes is not set aside for the whole line. A box that gets none for its address space or
its segments fails on its own, as [below](#commands-joined-by-bars).

The session never waits for the disk. It takes one [step](../../System/Sessions/ShellHost+DataDisk.swift) per turn
and reads the console in between, so Ctrl+C ends a launch from a disk that stopped answering, however much was
typed before it. The late answer finds its channel closed, and its pages go back. Questions given up on a
stopped disk wait in a queue of four. When it is full, a launch is refused at once.

| What is wrong | What the user reads |
| --- | --- |
| The image is absent, or has another size or other bytes than listed | `stamp: not started: image is incomplete` |
| No box could hold it | `stamp: not started: image is too large` |
| The program was removed between the decision and the reading | `stamp: not started: not installed` |
| There are no pages for it | `stamp: not started: no memory for the image` |
| The store or its domains are gone, or too many questions wait for them | `stamp: not started: the data disk cannot be read` |
| The bytes are the listed ones and no program | `stamp: not started: not an ELF file`, or another reason of the ELF reader |

The allowance has room for four of the largest images, one for each command a line may join, and for one
transfer. With room for fewer, a line of installed programs could wait for its own pages. It is a limit: only
images on their way to a box take pages.

The programs domain has no supervisor. After a fault in it nothing installed can be started until the next boot.
The storage domain below it restarts, and the programs domain asks the new life again. A
[task of its own](../../Domains/Services/Programs/StoreWatch.swift) takes the right to each new life, so
any number of them may pass while nobody starts a program. The digest finds
damage, not intent: who may write the disk chooses what is on it.

### The catalog and what becomes of a launch

[ShellProgram](../../System/Sessions/ShellProgram.swift) declares each command once: its program,
its name, what it does and whether it reads input. `help` is built from that list. The
interpreter asks for one entry at a time by position and gets a
[value of fixed size](../../Protocols/ShellSession/ShellCatalogEntry.swift), or nil past the end.
Names have up to 32 bytes and descriptions up to 48, all printable ASCII. `CommandCatalogTests`
compares the commands with the program inventory on the host and rejects a second name, a name the
interpreter keeps for itself and a text over its limit. The installed programs follow the
shipped commands in the same list, each with a mark after its description.

Being in the catalog, in the image and in a session's rights are three separate things, and each
can stop a launch:

| What the session finds, in this order | What the interpreter gets | What the user reads |
| --- | --- | --- |
| The request's framing or a limit is broken | `invalid` | `Invalid command.` |
| Neither the catalog nor the data disk has such a name. A program the image carries for tests is no exception | `unknown` | `Unknown command. Type help for commands.` |
| This session may not launch it, or has started a program for this batch already | `refused` | `Permission denied.` |
| The image does not carry its program | `unavailable` | `This system does not carry the command.` |
| It follows a bar, and reads no input | `takesNoInput` | `Takes no input from a bar.` |
| The kernel has no thread stack for it | `noThread` | `greet: not started:` and the reason |
| Its address space or image cannot be set up | `notStarted` | The same |
| It exits | `exited` with the signed status | Nothing for 0, else `greet: exited with 2` |
| It faults | `faulted` | `greet: stopped by a fault:` and what it did |
| Ctrl+C or the end of the session stops it | `cancelled` | `^C` |

Each message has one author. The interpreter words the first four, for which nothing was
allocated. The session words the rest, because the reason or a fault's address is the kernel's:
the interpreter learns only the kind of ending
([ShellResult](../../Protocols/ShellSession/Messages.swift)). A refused thread leaves the domain,
its console writers and its address space returned, and the same command runs once a stack is free.

A batch of input ends with the line, so it holds one command at most, and the session starts one
program for it at most. An interpreter that asks for a second one is refused, also once the first
one has ended and was joined. It has room for one answer. The session keeps an answer that does not
fit and reads nothing more from the interpreter until that answer is taken, so the answers come in
the order of the requests.

### Commands joined by bars

`version | count` joins the output of `version` to the input of `count`. A bar outside quotes separates
commands, with or without spaces, and stands in a word between quotes, so `greet a|b` greets `a` and
asks for a command `b`, while `greet "a|b"` greets `a|b`. A line joins four commands at most, each with
the limits of a single one, and all their words share the 96 bytes of one request. A missing command next
to a bar, a fifth command and a command of the interpreter's own, such as `help | count`, refuse the
whole line before the session hears of it.

The session checks the whole request before it allocates anything. Its framing comes first, then each
command in turn, in the order of the table above, and a command after a bar must read: nobody would hold
the end of its pipe otherwise, and the command before it would wait for ever. The first refusal refuses
all of it. It carries the position of its command, and the interpreter puts the name before the message
when there are several: `nosuch: Unknown command. Type help for commands.` The right to launch both
commands is enough to join them: both answer to the same user and write to the same console.

[ForegroundProgram](../../System/Sessions/ForegroundProgram.swift) makes every pipe and channel, then
its [ProgramGroup](../../System/Sessions/ProgramGroup.swift) starts every box, the last one first:

| Command | Handle 1 | Handle 2 | Handle 3 |
| --- | --- | --- | --- |
| Only one | console | console | typed input if the catalog says it reads |
| First | its pipe | console | typed input if the catalog says it reads |
| Any other but the last | its pipe | console | the pipe before it |
| Last | console | console | the pipe before it |

What is typed, Ctrl+D and the demand for input concern the first command alone. Each turn shows the
last command's output, then the diagnostics in the order of the commands, with nothing between them, so
unfinished lines of two commands can meet on one line. The launch is over when every box has ended and
every channel is empty. Each command that ended in a way worth telling has its own line, in their order,
and the interpreter gets the ending of the last one that did not exit with 0. When a box got no thread,
the others were stopped before any ran, and the interpreter gets `noThread` for the whole launch: those
stops are no cancellation. Ctrl+C stops them all, and so does the end of the shell's life.

A command whose pipe told it that nobody reads any more ends with 141 unnoticed: in `reader lines | greet`
the endless writer has nothing else to end for. The same status from a command whose pipe refused
nothing is its own, and is told. A box that fails after it started, for memory or for a bad image of the
kernel's own, fails on its own while the others may run: its pipes close, so the others see the end of their input or a
lost reader.

### Input and control keys

The boot thread is the only reader of the serial port and the keyboard. It never waits for a
program: [ShellHost](../../System/Sessions/ShellHost.swift) works in turns, and each one reads
the console, gives the child at most one line, and shows one buffer of each of its streams. A
turn that moved something is followed by the next at once, and one that did not by a tick's
sleep.

- **One place for what was typed.** Every byte passes through
  [Typeahead](../../Kernel/Support/Console/Typeahead.swift), a ring of 4 KiB that is
  allocated once. It turns a carriage return, or one with a line feed, into one line
  ending, remembering the last byte of each source apart, so a pair split between two
  reads or two owners still ends one line.
- **One line for one owner.** The interpreter gets bytes no further than the end of a line. A
  program gets a line only while it waits for one, after what it wrote before it waited has been
  shown, so a question comes before the echo of its answer. The rest stays for whoever is
  next. A command, its answer and the next command can be pasted together. A program that does not read takes
  nothing. When a program ends in the middle of a line, the rest of that line is thrown away.
- **Nothing for an owner that failed.** When the interpreter fails, or a program fails without exiting,
  everything typed for it goes too, so an answer or an old command never runs at the next prompt. A
  long paste may still be on its way, so before that prompt the session throws away what arrives until
  the console has been silent for two ticks, for half a second at most. A paste that goes on longer,
  or pauses for longer, cannot be told from new typing. An exit with any status keeps what follows,
  and so does Ctrl+C.
- **Too much at once.** While a program runs or a request waits for the data disk, the session goes
  on reading to see Ctrl+C. What does not fit in the ring is lost, whole lines at a time, and the user
  is told once. At any other time the session leaves bytes in the port instead, and nothing is lost.
- **Ctrl+C** stops the program, whether it computes, reads or waits to write, and shows `^C`.
  Everything typed before it and not yet taken is thrown away, from both sources, and what comes
  after it is kept. At the prompt it clears the line being edited. The key travels with the
  input, so it stops a program that its command has not started yet. A program that has
  already ended keeps its own ending.
- **Ctrl+D** ends the input of the program in front, after the part of a line already typed. The
  interpreter ignores it at an empty prompt, and refuses a command that holds one.
- **The two streams.** Each keeps its own order. Between them there is no order: every turn
  shows at most one buffer of output, then one of diagnostics, and adds nothing between them.

### Swift application runtime

A Swift program, a command in `Commands/` or a test program in `Tests/Guest/Programs/`, is a type
marked `@main` with a synchronous `static func main()`. It prints with the standard library's `print`
and names no handle, address or trap. [Runtime/Swift](../../Runtime/Swift/) supplies the rest.

- **Start.** The compiler turns `@main` into a C function, `int main(int, char **)`.
  `_start` in [start.c](../../Runtime/Swift/start.c) calls it with the words the kernel put on
  the box's stack. The word the kernel leaves in x0 is not passed on.
- **Words.** [CommandLine](../../Runtime/Swift/CommandLine.swift)`.arguments` is an array of
  `String`, made anew at each call: the command's name, then its operands. It is empty for a
  program started without words.
- **Input.** `readLine()` of the standard library calls `swift_stdlib_readLine_stdin`, which
  [input.swift](../../Runtime/Swift/input.swift) defines, another module no program imports. It
  writes the waiting output first, asks for 1 KiB a call, all a pipe holds, and keeps what
  follows a line for the next one. A console gives at most 64 bytes of it. A line comes whole, so one
  longer than the program's heap ends the program at the failed request for memory. `readLine()` returns `nil` for the end and for a failure
  alike, so the runtime remembers the failure and the program cannot exit with 0.
  [StandardInput](../../Runtime/Swift/StandardInput.swift)`.readLine()` throws an `InputError`
  instead: no input was granted, or a line was thrown away.
- **Diagnostics.** `print("…", to: &diagnostics)` writes to a
  [StandardError](../../Runtime/Swift/StandardError.swift), in one call and without a buffer.
- **Output.** Embedded Swift's `print` calls `putchar` for every byte.
  [output.swift](../../Runtime/Swift/output.swift), a module no program imports, collects the bytes in 1 KiB of the
  program's zeroed data and makes one `write` call per line or full buffer. The kernel
  copies them into the console channel before the call returns.
- **Exit.** When `main` returns, the runtime writes what is left, without adding a line
  feed, and exits. `exit(_:)` does the same with a status of the program's choice. A stop or
  a fault ends the box at once, so bytes still in the buffer are lost, and those the
  channel took are shown.
- **Failure.** `print` reports none, so the runtime keeps the first refused
  write until the exit. Nothing is written after it, and a status of 0 becomes 1. After a short
  write the runtime sends only what is left, and the answer to that decides. A write that takes
  nothing counts as refused.
- **A lost reader.** When the output answers `readerGone`, the program ends at once with
  status 141, from `print` or from the flush before a read. Its code cannot see
  the loss, and one that prints without end would go on for ever. Shells report the same number for
  a broken pipe, but here it is an ordinary status, which any program may choose: someOS has no signals. If
  the loss shows only at the exit, a status other than 0 that the program chose stays. Diagnostics do
  not follow this rule. The number is in [Trap.h](../../Runtime/ABI/Trap.h), for programs and their parents.
- **Heap.** Swift allocates through `posix_memalign` and `free`, which
  [heap.swift](../../Runtime/Swift/heap.swift) defines over one
  [BoxHeap](../../Kernel/Support/Box/BoxHeap.swift). Its blocks are the
  [kernel heap's](Memory.md#the-heap) `BlockHeap`, compiled into the program, so both keep
  the same headers, free list and checks. The box's heap only grows at its end. When no
  block fits, the program asks the kernel for just the pages that are missing, and they
  join a free block at the end. Nothing is asked for before the first allocation, and no
  page goes back before the box ends.

Classes, arrays, `String`, interpolation and `print` of a `String` work, as do `print` of
`StaticString` values, integers and `Bool`, which need no heap. A NUL ends a `StaticString`
early, as the standard library's loop stops there. What compares strings by character,
counts their characters or hashes them needs Unicode tables the runtime does not have, and
a `Dictionary` or `Set` may need the seed `arc4random_buf`. Such a program fails to link,
with the missing name. So does `String(cString:)`, which calls C's `strlen`. Strings can still be
compared by their `utf8` views. The compiler's entry returns 0, and an error thrown from `main() throws` traps, which ends the box with a fault.

A failed request for memory leaves the heap as it was, but Swift has no way to report one:
the runtime stops at a `brk`, and the kernel ends the box with `breakpoint`, as for any
failed check of Swift's. A block given back twice, or never given out, ends at `udf` with
`undefined instruction`. The check reads the word before the pointer, so it catches a
mistake, not a forgery. Alignments go up to a page.

The budget of 64 pages is for the whole box. The tables, the 16 pages of stack and the
program itself leave some 34 pages, 136 KiB, for the heap. An array that grows by `append`
copies itself into storage twice the size while the old one is still alive, so the last
copy needs both at once: an array of `Int` stops at about 8 thousand elements.
`reserveCapacity` avoids the copies.

The linker keeps only the routines the entry reaches. `memset`, `memcpy` and `memmove` come
from the kernel's [CompilerRuntime.S](../../Kernel/Arch/aarch64/Runtime/CompilerRuntime.S).
`print` of an integer calls the last. `make test-swift-apps` checks the runtime, the images
and the running programs. The programs it runs, from [printer](../../Tests/Guest/Programs/Runtime/printer.swift) to
[statistics](../../Tests/Guest/Programs/Runtime/statistics.swift), are in the bundle but are not shell commands.
A program that never allocates is linked without the heap, which the test checks too.

### System information

`ProcessInfo.processInfo` tells a program which system runs it, with Foundation's names and
types: `operatingSystemVersionString` (`0.1.0-dev`), `operatingSystemVersion`
(`OperatingSystemVersion`, 0.1.0), `isOperatingSystemAtLeast(_:)`, and someOS's own
`operatingSystemName` (`someOS`). Nothing else of Foundation is there, nor its binary
interface. [ProcessInfo.swift](../../Runtime/Swift/ProcessInfo.swift) and
[OperatingSystemVersion.swift](../../Runtime/Swift/OperatingSystemVersion.swift)
are compiled with every Swift program, and the linker drops their code from those that do not
use them. A program that uses another class keeps the 148 bytes of `ProcessInfo`'s class
metadata, as the compiler puts a module's data in one section
([Traps](../TRAPS.md)). The kernel and the host tests know neither name, so a port of Foundation replaces both
in that one place.

The one instance is made on first use and lives as long as the program, its strings with it.
It reads the version once with [VersionNumber](../../Kernel/Support/Identity/VersionNumber.swift):
three decimal numbers, then optionally a hyphen and a suffix of ASCII letters, digits, dots
and hyphens. The suffix shows in the text and does not count in a comparison, which takes
the numbers in order, major first. The host tests check the version in `SystemIdentity.swift`
against this grammar, and a program built with another traps when it first asks.

The information is compiled in: [RunningSystem](../../Runtime/Swift/RunningSystem.swift)
reads `SystemIdentity`, which is the running system's only because every program is built into
its image. A program loaded from a disk will need the system that starts it to hand this over
in what describes the launch, so that a program built for version X and run on Y says Y.

## Hardware domains

A box runs a program at EL0, in an address space of its own, with only the capabilities its maker
handed it (invariant 14). `Kernel/Core/Domains/HardwareDomain.swift` is the
box as the kernel sees it; the CPU's part is in `Kernel/Arch/aarch64/Box` and
`Exceptions/BoxEntry.S`, the pure logic in `Kernel/Support/Box`.

- **The address space.** Each box has its own level 0 table (`BoxAddressSpace`). Entry 0 is a copy
  of the kernel's entry 0: the same level 1 table, so every kernel mapping, present or later, is
  in every box, and all of them are EL1-only, never executable at EL0 and global. Entry 1 is the
  box's 512 GiB from `0x80_0000_0000`, mapped with the three box uses of `MemoryUse`: `AP[1]` set,
  so EL0 may reach them, `PXN`, so EL1 never runs them, and `nG`, so their TLB entries carry the
  box's address space identifier, 1 to 255, from `KernelMemory`. The region keeps bit 63 clear,
  which an Embedded Swift program in a box will need.
- **Starting a thread.** `HardwareDomain.start` gives the box its grants before asking
  `Scheduler.spawnIfStackFree` for a thread. If the stack is unavailable, the caller gets a
  box that has already ended. The kernel closes that holder's slots before returning, so
  the foreground reader can drain the console and `join()` immediately returns
  `DomainEnd.threadUnavailable` with the memory error. With every slot in use the shell
  reports `version: not started: every thread stack slot is in use` and accepts the next
  command. This path takes no box frames or address space identifier. Returning a stack
  makes its slot available to a later launch, with the backing pages still mapped.
- **Its frames.** A box gets one run of 64 page frames when its thread loads the program, and its tables, program,
  stack and heap all come from that run (`BoxFrameBudget`); the whole run goes back when it ends.
  A box that asks for more than its budget is refused; the kernel does not run short.
- **Loading a program.** A program is an ELF executable (`ELFImage`, in `Support`, tested on the
  host against crafted files). The loader takes only a 64-bit little-endian AArch64 `ET_EXEC` with
  no dynamic linking, whose loadable segments each start on a page inside the program area
  (`BoxLayout.programArea`: from 512 GiB up to the stack's guard), go up without sharing a page,
  have no more bytes in the file than in memory, and are never both writable and executable, with
  the entry in an executable one; anything else ends the box before a page is mapped, `not started`
  with the reason. Each segment is mapped for what its flags allow, `boxCode`, `boxConstants` or
  `boxData`, filled with its file bytes and zeroes after them, `.bss` included.
- **Where a program's file is.** A box starts from a [ProgramImage](../../Kernel/Core/Domains/ProgramImage.swift):
  a program in the kernel's constants, by its ID, or a [StagedImage](../../Kernel/Core/Domains/StagedImage.swift),
  a file in a page buffer that the kernel holds, with its length. Both go through the same checks and the
  same copy into the box's frames. A bundled file is checked by its box, a staged one when the kernel takes its
  pages, so a launch learns of a bad one before it starts anything. The box lets the image go once it has loaded it, before the program
  runs, so the pages of a staged file go back to the allowance they came from and do not wait for the
  program's end. When no thread is free, they go back before `start` returns.
- **A mapping is whole or nothing.** `BoxAddressSpace.load` checks everything before it takes a
  frame or writes an entry: that the pages lie in the region (`BoxLayout.pages`, which refuses a
  count or an address before any arithmetic on it could overflow), that none is mapped, and that
  the budget holds the pages and every table their mapping needs
  (`TranslationTables.newTableCount`, counted on the tree as it is). Nothing between the checks and
  the mapping yields the CPU, so the mapping cannot fail halfway; a refusal leaves the box as it
  was, free to ask again.
- **The heap.** It starts empty on the page above the last segment. `growHeap(pages)` maps that many
  pages of zeroes at its end and returns the new end; zero pages returns the end as it is; a count
  that would reach the stack's guard, or that the budget cannot give with its tables, is refused
  with `noMemory`, and the heap's end stays where it was.
- **Into EL0 and back.** The box's thread calls `Machine.runBox`, and `arch_run_box` pushes the
  thread's callee-saved registers and its interrupt mask, masks interrupts, puts the box's table
  and identifier in `TTBR0_EL1`, loads the box's registers from its frame (`BoxRegisters`, laid out
  by `include/BoxFrame.h`, which the assembly and Swift share) and enters EL0 with `eret`. The
  box's PSTATE is forced to EL0 with interrupts unmasked, whatever the frame holds. When the box
  takes an exception, vector 8 or 9 pushes its x0 and x1 on `SP_EL1`, which still points at what
  `arch_run_box` saved, and `box_exit` stores every register of the box in the frame, with
  `ESR_EL1` and `FAR_EL1`, restores the thread's registers and mask, and returns from
  `arch_run_box`. `FPCR`, `FPSR` and `TPIDR_EL0`, which a box sets at EL0 and of which the CPU has
  one each, are kept the same way: the kernel's values are saved on the way in and given back on
  the way out, so a box's rounding mode, flags or thread word never reach kernel code
  (`SharedRegisters`). So no Swift runs in exception context on the way out of a box, and the exception
  paths stay the two of the kernel's own.
- **Interrupts while a box runs.** The box's vector does not serve an interrupt: it leaves it
  pending. When `box_exit` restores the thread's mask, the CPU takes it again, now from EL1,
  through `interrupt_entry` and `kernelInterrupt` like any other; then `runBox` returns
  `interrupt`, and the box's thread yields before it enters the box again. A box that never makes
  a call still gives way at every tick: boxes are preempted, the kernel is not.
- **Calls.** `svc #0` with the call's number in x8 and its arguments in x0 to x5; the result, or
  a negated `TrapError`, comes back in x0. `TrapCall` decodes the registers into a typed request,
  in `Support`, tested on the host. Today there are four calls, `write(handle, address, length)`,
  `exit(status)`, `growHeap(pages)` and `read(handle, address, length)`. A call runs on the box's thread in thread context, so it may block; the kernel
  does not. A program includes `Runtime/ABI/Trap.h` for the numbers and, in C, an inline
  function per call; a host test (`TrapHeaderTests`) fails when the header and the Swift enums
  differ.
- **Reading.** `read` gives up to 64 bytes of what waits in the console's input `handle` names, and waits
  while there is nothing. A pipe has other rules, below. It returns 0 at the end of the input, again at every later call, and
  `lineDiscarded` once for a line that was thrown away. The whole range is checked for writing before any byte
  is taken, so a refused read loses nothing, and a read of zero bytes returns 0 at once without
  looking at the address. The kernel copies through its own map of the box's frames,
  page by page. While a box waits here, its console channels hand over even a line that is not
  finished, so a prompt is seen before the answer.
- **Pipes.** A [BytePipe](../../Kernel/Core/Domains/BytePipe.swift) makes one box's output another's
  input: a ring of 1024 bytes with a writing and a reading end, each a capability of its own. Whoever makes
  the pipe hands out the ends and then has no part in it. The pipe knows no lines: what was written can be
  read at once, and one read gives up to all the pipe holds.
  - A write waits until all its bytes are in. If the reader's box ends meanwhile, the write returns how
    many the pipe took, and every later one answers `readerGone`. What nobody read is dropped. A writer
    stopped while it waits adds nothing more, even when the reader makes room before it ends.
  - A read waits while the pipe is empty and its writer lives. Once the writer's box has ended, the reader gets
    what is left and then 0 for good. It looks the same whether the writer finished, failed or was
    stopped: only their parent can tell.
  - The ends learn of each other through the slots. Every end of a box closes its slots, so a fault
    needs no case of its own. Each change wakes all who wait at the other end, for the reason given for the
    console channel below. `BytePipeState` (`Support/Pipe`) holds the bytes, the ends and who waits.
- **Starting and stopping.** A box starts with one word in x0: its parent's, or the program's own
  (`BundledProgram.argument`; the programs that attack the kernel get the address of its first
  page, which only `Arch` knows). `stop()` asks a box to end; it ends with `stopped` when it next
  leaves the CPU, within a tick, or at once from a write that waits for room or a read
  that waits for input, at a console or a pipe: the stop wakes that wait. A box records the ticks it started and ended at and how often an
  interrupt took the CPU from it.
- **Words.** A parent may give a box up to nine words, 96 bytes with their terminators
  (`BoxArguments`). The kernel writes them as one record of 176 bytes at the top of the stack, ten pointers
  and then the bytes, and starts the box with the stack pointer at the record, their count in x1
  and the record's address in x2. Both registers are zero for a box without words.
- **Capabilities.** Each capability a box is handed when it is made becomes a slot the box holds,
  in the same table as typed domains' capabilities (`DomainRegistry`); handle `n` names the slot of
  the `n`-th, from 1, and there is no other way to name anything. A write looks the slot up for the
  box, so a slot that closed answers `badHandle`; the box's end closes all its slots. A handle may be
  left empty, and those after it keep their numbers. There are four kinds: the two
  ends of a pipe, above, and two that reach a console. A `ConsoleInput` can only be read: a
  buffer of 128 bytes that the console's owner fills a line at a time and never waits for. A
  console endpoint can only be written: a `ConsoleChannel`, a bounded buffer the box's thread fills and the
  console's owner drains, each line under the channel's name. A full channel makes the box's
  thread wait. A drain or stop wakes all waiting writers to recheck the buffer and their own stop
  requests under the kernel lock. A single wake could strand another writer with room to write,
  or wake the wrong writer when one stops. `ConsoleChannelState` (`Support/Console`) holds the bytes
  and the waiting writers and says whom to wake. The kernel reads the bytes as a `Span<UInt8>` over its own map of the box's frames,
  which cannot outlive the call.
- **A box's memory, read by the kernel.** The kernel never dereferences a box's address. It
  looks the range up in the box's own record of what it mapped (`BoxMappings`), takes the page
  frames behind it, and reads them through its own map of RAM (`MappedBytes`), whichever tree is
  active. A range that is not all mapped, or not writable for a write into the box, is refused
  with `badAddress`.
- **Box fault handling.** `BoxException` decodes the syndrome: a call, or a
  `BoxFault` with what the box did and where, which its maker reports.

- **The end.** On the box's thread, after its last run: `TTBR0_EL1` back to the kernel's tree
  (`arch_kernel_translation_table`, identifier zero), `TLBI ASIDE1IS` for the box's identifier,
  then the frames and the identifier go back, and its channels close.
- **Programs.** What boxes run is built apart from the kernel with the same toolchain: the
  commands the system ships, in `Commands/`, and the programs only tests run, in
  `Tests/Guest/Programs/`, by what they test (`Isolation/`, `Memory/`, `Runtime/`, `Scheduling/`).
  `Runtime/` holds the ABI they share, `Runtime/ABI/`, and their runtimes. Each assembly, C or Swift program is an ELF linked at the start of a box's region by
  `Runtime/ABI/box.ld`, which gives code, constants and data pages of their own and so a segment
  each. Freestanding C programs share `_start` in `Runtime/C/start.c`. It
  calls `main` with the box's word and exits with its result. Swift programs have a
  [runtime of their own](#swift-application-runtime). The kernel has already set the stack
  and zeroed `.bss`. The inventory in [mk/programs.mk](../../mk/programs.mk) declares each program
  once: its ID, which is the raw value of its `BundledProgram` case, its name, its runtime (`asm`,
  `c`, `picolibc` or `swift`), its source, the groups of kernels that carry it and any linker
  scripts of its own. Make stops at a broken declaration, and a host test compares the declarations
  with both enums and the program folders (`BundleListTests`). Each kind of kernel is built with a
  program profile, the groups it carries: `direct`, `product`, `efi-test`, `swift-apps` or `empty`;
  a kernel variant is pinned to its profile, and every self-test kernel has one. A kernel carries
  each program in one of its profile's groups, once, in the order of their IDs: the direct programs
  (IDs 0–15), the commands `version`, `greet` and `count` in the product and the desktop, both with the `hello`
  probe in the instrumented EFI kernel, every program in the Swift programs' kernel and the session
  fixture, and none in the network, the other graphics and the early self-test kernels. Every program still has its build rules; a profile
  changes only what is bundled. `Tests/Programs/check-bundle.py` checks each profile's linked kernel
  against IDs it lists by hand. The build makes
  each image by its runtime's rule, fails for a program whose source or script is gone even when an
  old image is left, copies it without symbols and debug information, which the loader never reads
  and the kernel's 2 MiB has no room for, and writes the list as `bundled-programs.h`, from which
  `Box/bundle.S` makes the labels around each image's bytes (`.incbin`) and the table the kernel
  reads: a row for each program, its ID, address and byte count (`include/BundleTable.h`). The boot
  checks the table once, after the kernel heap exists (`BundleTable` in Support): no more rows than
  programs, each naming one, no two the same. A program is then found by its ID. A box whose
  program the image does not carry ends `not started: not in this image` before any of its address
  space is made, and its grants are given back. `heapedge` adds one section to the layout
  with a script of its own, `Tests/Guest/Programs/Memory/heapedge.ld`.
- **The C library.** The programs on the `picolibc` runtime are compiled against picolibc and
  linked with it and with its port, `Runtime/Picolibc/`: everything picolibc asks of an operating
  system, over the trap interface. `start.c` is `_start`, which runs the constructors, then `main`,
  then `exit`; `system.c` gives `sbrk`, the program break `malloc` moves, over `growHeap`, and
  `_exit`; `console.c` gives `stdin`, `stdout` and `stderr`, one stream whose characters gather in a
  buffer of 1 KiB and go to the console handle in one `write` per line. `box.ld` lays out the lists
  of constructors and destructors under the names picolibc reads (its exit handlers run from the
  last entry), and the programs are linked with `-z norelro`, so that those lists and the table of
  weak symbols' addresses share the data segment. A function picolibc needs and the port lacks
  fails the link, by name.

## Typed domains

A typed domain runs in the kernel address space. The compiler, build configuration
and source checks restrict which operations it can perform. The kernel manages its
thread and lifetime through [TypedDomain](../../Kernel/Core/Domains/TypedDomain.swift).

- **Folders.** [mk/modules.mk](../../mk/modules.mk) registers each domain once, in one of three
  groups with a folder each: drivers in [Domains/Drivers](../../Domains/Drivers/), services in
  [Domains/Services](../../Domains/Services/), and the domains only tests start in
  [Tests/Guest/Domains](../../Tests/Guest/Domains/). The folder's name is the module's. The build
  refuses a module name registered twice, a domain whose folder holds no source and a folder it
  does not register. The groups share the domain rules below, so no driver or service can import
  a guest domain. Each group's modules are built into a folder of their own. The EFI kernels build
  the drivers and services alone, and their `Core` searches only those two folders.
- **Imports.** A domain can import `someOS`, service protocols and the approved
  libraries. It compiles without the kernel's package name. The `someOS` module
  re-exports `_Concurrency` and defines `DomainProgram`. A program's entry point
  takes a borrowed grant through `static func run(_ grant: borrowing Grant) async`.
- **Capabilities.** A capability is a `~Copyable, Sendable` value identifying a
  kernel slot. Only package code can construct it or use `KernelLink` directly.
  The compiler treats strict memory safety violations as errors and checks shared
  state under Swift 6 concurrency rules.
- **Source checks.** [check-domain.sh](../../Tools/check-domain.sh) rejects explicit
  `unsafe` operations and checks the compiler's parse tree for disallowed attributes,
  imports and nonliteral initializers of global and static constants. A nonliteral
  initializer could run in the first domain to access it, tying shared state to that
  domain's heap. [Rejected fixtures](../../Tests/Build/Rejected/Domain/) exercise
  the restrictions. [Accepted fixtures](../../Tests/Build/Accepted/Domain/) cover
  supported constructs.
- **Its thread and its arena.** `TypedDomain.start` spawns a kernel thread that makes the domain's
  arena, a `Heap` over one run of as many page frames as its program asks for
  (`DomainProgram.heapPageCount`, 64 unless it says; `KernelHeap.makeArena`), registers the domain in
  `DomainRegistry`, and starts the first task. Its own code (`OwnCode`) runs while the thread's
  heap word names the arena and its depth word is zero: thread-local words, so the allocation
  hook, the acting holder and the fault path read them without touching an object. There the
  allocation hook takes the block from the arena, and `free` gives an arena's own block back to it
  with no kernel entry; any other `free` is kernel code, which finds the arena that holds a pointer
  by its address. Every kernel entry a domain can reach (a capability's service, the job hook, a
  free of a kernel block) runs in `TypedDomain.asKernel`, which raises the depth, so what the
  kernel makes meanwhile comes from its own heap and a fault in it stops the kernel.
- **Its two stacks.** The thread's stack is the kernel's; each life also takes a second stack of
  the same size from the thread-stack region, and the domain's own code runs on it, through
  `SP_EL0` (`SPSel` 0). An exception selects `SP_EL1` by itself, and `asKernel` switches to it
  before it raises the depth, through `arch_call_closure_on_kernel_stack` (`Threads/abandon.S`):
  so however deep the own code goes, the kernel's frames are on a stack it cannot have filled, and
  a domain that recurses to its guard and then calls the kernel, or takes a tick, faults alone.
  The interrupt frame keeps `SP_EL0`, which every return through it restores: a preempted thread
  comes back after other domains moved it. The trampoline puts back what it left too, so `SP_EL0`
  is not part of a context switch. The first
  task's grant stays with the kernel, in a kernel heap block; the task holds a `LentGrant.Lease`,
  a pointer, so it counts no reference to anything of the kernel's.
- **Its jobs.** The runtime enqueues every job through `KernelExecutor.enqueue`. A job is a pointer to
  its task, or an actor's turn to the actor, which the domain made in its arena; so the executor
  gives a job whose address lies in an arena to that domain's queue, and the domain's thread runs it
  on the domain's executor. Child tasks, unstructured tasks and actors all follow without an
  executor preference.

### Failure and recovery

- **Its faults.** Each job runs as abandonable code: `arch_run_abandonable` (`Threads/abandon.S`)
  pushes a resume frame of the callee-saved registers, the interrupt masks and the depth on the
  kernel stack, puts its SP in the thread's resume word, selects `SP_EL0` at the top of the own
  stack, and calls the job's C entry with a pointer to two unowned words, the job and its executor.
  When the domain's own code fails a run-time check (`brk #1`) or overflows its own stack,
  `kernelFault` records a `DomainFault`, leaves the exception's handling, and `arch_abandon` selects
  `SP_EL1`, loads the resume frame's SP and returns from it, clearing the fault path's flag and
  restoring the masks; when its arena is full, the allocation hook does the same from thread
  context. The frames above are never returned from, so none may hold a counted reference: the arena
  is reached through the thread's word, unretained, and the job and the grant as uncounted words.
  The thread then ends the domain as below, and `join` says, for example, `stopped by a fault: a
  run-time check failed at 0x…`. Its runtime state still names the faulted task, but the thread runs
  no task again. A fault anywhere else, in kernel code a domain called included, stops the kernel as
  before: the kernel contains only a fault that came through vector 0, from code on `SP_EL0`
  (`Fault.isFromOwnCode`), and only while the thread's words say own code runs; a fault on `SP_EL1`
  is the kernel's, whatever the words say.
- **No switch in own code.** `Scheduler.requireMaySwitch()` panics while own code runs: own code
  leaves its thread only when a tick preempts it, through `kernelPreempted`, at the kernel's depth.
- **Preemption.** `kernelInterrupt` returns whether to preempt: a tick, while the interrupted
  thread runs a domain's own code inside a job (`OwnCode.isPreemptible`: the heap word set, the
  depth 0, a resume point). `interrupt_entry` then leaves the interrupt frame where it is and
  returns, with every class masked, to `arch_preempted` (`Exceptions/Vectors.S`) instead of to the
  interrupted instruction: the exception is over, and the thread is in its own context below the
  frame, on its kernel stack. `arch_preempted` calls `kernelPreempted`, which raises the depth, unmasks, and calls
  `Scheduler.yield()` as kernel code; back on the CPU, it masks, lowers the depth and returns, and
  `arch_preempted` restores the frame and returns to the instruction. Kernel code is never
  preempted, so nothing the kernel keeps by hand changes; a domain's arena changes run as kernel
  code under the arena's own lock, as another core's kernel code may free into the same arena
  (Cores, item 10). A channel wait
  may be preempted between finding the channel full or empty and registering, so the registration
  checks again and wakes the task at once when the channel changed (`ChannelState.waitToSend`).
- **Stop.** `TypedDomain.stop()` asks the domain to stop, for good: its thread looks between jobs,
  after every preemption (where it abandons the running job as a fault does), and in a console
  write that waits for room (`ConsoleChannel.write(_:stoppingWhen:)`). The domain then ends
  `stopped by its parent`.
- **No stack free.** A domain whose thread, own-code stack or arena cannot be made ends
  `not started: …`, with the reason, and gives back what it took (`Scheduler.spawnIfStackFree`,
  `KernelHeap.makeThreadStack`); a supervisor with no stack for its own thread ends its domain
  unstarted (`TypedDomain.endUnstarted(for:)`). `make test-stack-starvation` holds every stack the
  kernel can make and starts three such domains.
- **Restart and supervision.** `startRestartable` snapshots the slots the domain holds, its grant's,
  as lent: every life's end closes all its other slots but spares these (`SlotTable.closeAll(heldBy:
  sparing:)`), and `restart()` starts a new life, on a new thread and arena, lent the same grant.
  `dismiss()` closes the lent slots and lets the grant go. A `Supervisor` watches one domain from a
  kernel thread: it restarts it after a fault while its `RestartBudget` (`Support/Supervision`, 3
  restarts within 100 ticks) allows, and otherwise, or after a finish or a stop, dismisses it:
  `SupervisionState`, beside the budget, gives that one answer after every life. A
  driver is supervised on a fresh grant instead (`start(_:grantingEachLife:)`, invariant 25): each
  life is a new `TypedDomain` of the same name, started plainly, so its end closes every slot it
  held, a device's included, and the supervisor calls the composition root's closure for the next
  life's grant only after that; there is nothing lent to dismiss. After a stop no life starts; one
  that comes while the next life's grant is made ends that life before its first job. It
  counts the lives and keeps the endings of the last four only, so a domain that faults now and then
  for ever does not grow the kernel's heap. Messages queued in a lent channel are held by the
  kernel, so the next life receives them; a reply sender the dead life had received closes with it,
  and the asker sees `.closed`.
- **Its end.** The domain has finished when its first task returns, or a fault or a stop has ended
  one of its jobs, or a stop came between them. Its thread drops the jobs left
  and refuses, and counts, any that reach it later; drops its waiting tasks from every channel and
  clock it holds a slot of, so that none is woken into a freed arena; closes every slot it held; leaves the
  registry; gives the arena's frames back whole with whatever it still held (`Heap.end`, which reads
  only the region's header, never written after the region is added, so a job abandoned in the
  middle of an allocation cannot mislead it); and ends. `join` says `finished`, the fault, or
  `stopped by its parent`. A restartable domain's end spares its lent slots.

### Communication

- **Slots.** A capability (`Console`, `Sender`, `Receiver`) holds a slot name, an index and a
  generation. The slot, in `DomainRegistry`'s one `SlotTable` (`Support/Exchange`), records what it
  reaches and who holds it: a domain, by its holder number, or the kernel. Every operation reads who
  acts first (`TypedDomain.actingHolder`: the domain whose own code runs, else the kernel) and finds
  only that holder's slots, so a name a domain read from another is worthless to it. Closing a slot
  moves its generation on, so a stale name finds nothing. A capability closes its slot in its
  `deinit`. A slot is charged to whoever minted it, apart from who holds it, until it closes: a
  domain is charged for a limited number of slots of its own making, those it sent away inside messages
  and those its peers hold included, so it cannot make the kernel hold channels for it without bound; the
  kernel mints a grant's past that, charged to itself (`SlotTable.count(chargedTo:)`). Whoever makes the
  domain sets the limit (`TypedDomain.slotLimit`), 64 unless its need grows with the system's
  configuration, as [the web server's](Networking.md#web-site) does. The next life keeps it.
- **The services.** `DomainServices.install()` runs once at boot, before any capability exists:
  dropping a capability calls the services, the kernel's own capabilities' included.
- **Channels.** `makeChannel(of:capacity:)` gives a `Pair` of a `Sender` and a `Receiver` of one
  message type. Only a `Transferable` message travels: plain data (`BitwiseCopyable`), the
  capabilities, `Pair`s and optionals of them, and a protocol's messages. Its witness, which only
  the kernel's package can make, names the slots a message carries, so a message type that holds a
  reference into the sender's heap does not conform.
  `send` consumes the message: `someOS` names its slots and keeps the message in the task's frame,
  as a value, while the channel is full; the kernel calls back to box it, on the kernel heap, only
  once the channel has room and a receiver (`ChannelState.sendReadiness`), and its `Channel` queues
  the box with its slots, which pass from the sender to the kernel. `receive` passes them on to the
  receiver, and the kernel calls back to move the message out of its box into the receiving task's
  frame and lets the box go, as kernel code. So no domain's frame ever holds a box, and a domain's
  end, which frees its frames unreleased, leaks none. A capability sent is gone from the sender,
  which the compiler checks (`used after consume`). Below `someOS` nothing is generic: the channel
  holds `AnyObject` boxes and checks the message type by a token, and `Receiver` casts with
  `unsafeDowncast`, since a cast to a generic class crashes the compiler today.
- **Waits.** A full channel's sender and an empty one's receiver suspend their task, not the thread:
  the continuation goes to the channel as a `TaskWaker`, and the job it resumes is routed to the
  domain by its address. A send wakes every waiting receiver, and a receive every waiting sender,
  first to wait first; each tries again and waits again if another took its turn. Waking one would
  strand the others when the one woken is cancelled or its domain ends before it tries. A task's
  cancellation removes its waiter and the wait throws `cancelled`. Closing every sender ends a
  receiver's wait with `closed`; closing the receiver ends the senders' and closes the slots of the
  messages it never took.
- **Clocks.** A [MonotonicClock](../../Kernel/someOS/MonotonicClock.swift) in a domain's grant lets
  it read a time in nanoseconds that never goes back, and wait for a moment on it. Its kernel side,
  [DomainClock](../../Kernel/Core/Domains/DomainClock.swift), reads the system counter, or the time a
  kernel test sets. `sleep(until:)` suspends a task. `Receiver.receive(until:on:)` waits for a
  message and returns nil when the deadline came first, so one task can wait for events and for the
  nearest of its own deadlines, which may move closer each time. A grant is only lent, so a second
  task could not take the clock from it. With a deadline, the receiver checks for a queued message
  first, then cancellation, then the deadline, both on entry and when it resumes. A deadline is a
  lower bound. The scheduler looks at the clocks at each switch, usually once a tick. A wait with a
  deadline leaves its waker in the channel alone. The clock keeps the wait's id
  and the channel's slot, and ends the wait there as a cancellation does, so the task wakes once. A
  task that a message woke takes its deadline back from the clock.
- **Streams.** The [Transport](../../Protocols/Transport/) protocol gives a server in a domain the
  connections of a TCP port: a listener and a byte stream for each connection, whose channels and pages
  the server pays for. See [streams to servers](Networking.md#streams-to-servers).
- **A service whose lives are not the client's.** The storage domain and the web server that reads from it each
  have a supervisor. A channel ends with either life, so the kernel makes a new one and sends it to the other
  side, over a channel of channels that each life of the client gets with its grant
  ([SupervisedStoreRight](Storage.md#the-data-disk-of-the-interactive-system)).
- **Its console.** `Console.write` reaches `DomainServices` with the slot name; the line goes
  through the slot's console channel as a box's does, and a closed slot writes nothing. A console
  channel counts its slots, a capability handed on included, and closes when the last closes. The
  kernel reads several console channels with one reader (`ConsoleChannel.drain(_:into:lineStart:)`,
  channels that share one readiness event): it shows whole lines as they come from any of them, so a
  domain that waits for another never waits for its own console to be read. A line longer than a
  channel's buffer is shown in parts as they come; another channel's line may come between them,
  after the reader ends the part's line. A single reader drains the channels, allowing writers to wait
  when their buffers fill.

## Current constraints

| Design choice | When to revisit it |
| --- | --- |
| A typed domain has one thread and an arena of a fixed size, 64 frames unless its program says otherwise; a full arena ends the domain. A job routed by its address assumes the runtime's jobs are their tasks. | Many domains, a domain that must grow, a runtime whose jobs live apart from their tasks. |
| A domain's console write blocks its thread on the console channel. | A domain that must not stall when the console is slow. |
| One kernel reader shows all the console channels that share its readiness event, whole lines first; a line longer than a channel's buffer is shown in parts. | A console that many domains write to at once, or a log with its own buffer. |
| Slots a message carries count against their maker's quota, wherever they are, but against no quota of the domain they arrive at. | A domain that floods another with capabilities: a quota of what a domain holds as well. |
| Only a domain's own code inside a job is preempted; kernel code, a domain's included, runs until it gives the CPU away. | A kernel whose own work must share the CPU on time. |
| A domain's own-code stack is a thread stack, 16 KiB, taken for each life; the kernel stack has no check of its own depth beyond its guard. | A domain that needs a deeper stack, or many domains at once in the thread-stack region. |
| A supervisor watches one domain, with a fixed budget of 3 restarts in 100 ticks; a stop is for good; the slots lent to every life are those its grant held at the first start, or, for a driver, every life is a new domain on a grant the composition root's closure makes. | Supervision trees, restart strategies over several children, a peer that reconnects to a driver's next life by itself. |
| Only failed run-time checks, overflows of the domain's stack and a full arena are contained; a domain cannot cause another fault in its own code without `unsafe`. A fault in the middle of a runtime operation on shared state, such as a `swift_once`, is not undone. | A domain that faults while it receives, or a runtime with shared state a domain's code drives. |
| A box has one thread, a fixed budget of 64 frames and a fixed 64 KiB stack; its heap only grows; programs come from the bundle, static executables only. | A C library's `malloc` that wants memory back, threads in a box, programs from storage, shared libraries. |
| The C library's port gives `_exit`, `sbrk` and one console stream; `stdin` reads nothing; there are no files, no time and no `main` arguments. | A program that opens a file, reads input or asks the time: the POSIX personality. |
| picolibc is built with no thread-local storage and no locks, as a box has one thread. | Threads in a box. |
| A stopped box ends at its next interrupt or call. A stop wakes a writer waiting for room. | A parent that must end a box at once, whatever it waits for. |
| `nG` is checked only by the host tests' pinned bits: QEMU's TLB keeps no entry across a change of tables, so a global box page would not show in a boot. Two boxes under one identifier do show. | Real hardware, where a missing `nG` lets one box read another's page. |
| The two ends of a pipe are handed out when its boxes are made; a box can neither make a pipe nor pass an end on. | Programs that start programs. |
| A line joins four commands at most, with one foreground launch at a time; a box that cannot load fails while the others of its launch may run. | Background jobs, several foreground groups, a two-phase launch in the kernel. |
| A box's call blocks its thread; there is no asynchronous call interface yet. | Typed domains and the POSIX personality, which the vision gives an asynchronous interface. |
| The kernel's mappings are in every box's tree, unreachable from EL0 but walkable by speculation. | A CPU prone to speculative reads across privilege: then boxes get trees without the kernel (KPTI). |
| The kernel's image holds no Unicode tables, so a domain compares strings by their bytes. | Text that comes from people: sorting it, or finding it in another spelling (`libswiftUnicodeDataTables.a` of the toolchain). |

## Verification

`make test-fixture` checks what the compiler and source rules reject. `make test-boot`
exercises EL0 programs, repeated teardown and fault containment. `make test-domain-stops`
checks the return of resources when execution ends at kernel entries and waits.
`make test-console-writers` covers concurrent writers. The host tests compare console
and supervision state transitions with independent models.
