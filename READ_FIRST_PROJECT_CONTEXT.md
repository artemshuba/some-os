# Read First: SwiftOS Project Context

Read this before changing SwiftOS. It holds guardrails and stable invariants, not history — git is
the changelog. Last updated: 2026-12-12.

## How to use the documentation

- The owner's current instruction always wins. Docs are written by agents and can be stale: when
  they disagree with the owner or with the code, update the doc — never argue from it.
- Each decision lives in one file; link to it elsewhere instead of restating it. Don't record
  sprint narratives, test counts or line counts.
- Everything below marked **(default)** was proposed by Claude on 2026-12-11 and has not been
  confirmed by the owner. Treat it as the working assumption, and say so when a task depends on it.

| File | Owns |
|---|---|
| `READ_FIRST_PROJECT_CONTEXT.md` | Guardrails, toolchain, repository map, invariants, milestones |
| `docs/VISION.md` | The concept and the target architecture |
| `docs/CODE_STYLE.md` | How code is laid out, named, documented and tested |
| `docs/ARCHITECTURE.md` | The design of what is built, with a "where is X" table |
| `CLAUDE.md` | How work is done in a session |

## What the project is

- **A hobby operating system written for interest and fun** (owner, 2026-12-11). Nothing ships to
  users. A change is worth making when it teaches something or makes the system more interesting,
  not when it adds a checkbox.
- **Swift-first from the start** (owner, 2026-12-11): the kernel is Swift, and the system's own
  interfaces are designed for Swift instead of imitating POSIX and the C ABI.
- **The concept is in `docs/VISION.md`** (owner, 2026-12-11): the system's own software is isolated
  by Swift's type system in one address space, foreign code runs in hardware-isolated domains, and
  both live under one capability model; legacy software runs inside a POSIX personality; one kernel
  serves many products; the same system runs on a machine and hosted inside a Mac application. Read
  it before designing anything above the boot path.
- **The owner should come away knowing how it works.** Every landed change is handed over with a
  short explanation of the mechanism, not only a list of files **(default)**.

## Working choices

- **Language mode:** Embedded Swift (no runtime, no Foundation, no reflection) **(default)**.
- **Architecture:** aarch64 **(default)**. It is the host's own architecture, and QEMU's `virt`
  machine loads an ELF kernel directly with no bootloader.
- **Hardware:** QEMU only; no physical board until the kernel does something worth porting
  **(default)**.

## Toolchain

Checked on the owner's Mac on 2026-12-11. Both tools below were installed with the owner's
approval. Installing or upgrading anything else downloads software onto the owner's Mac: ask the
owner first, naming the package, its source and its size.

- **Swift 6.4.3, the swift.org release toolchain,** in
  `~/Library/Developer/Toolchains/swift-6.4.3-RELEASE.xctoolchain`. It builds the kernel, runs the
  host tests and formats the code. The Makefile calls its `swiftc`, `swift`, `swift-format`,
  `clang` and `ld.lld` by full path and never through `PATH`. `llvm-nm`, `llvm-objdump` and
  `llvm-objcopy` are in the same `usr/bin`, and are not on `PATH` either.
- **QEMU 11.1.4** from Homebrew, `/opt/homebrew/bin/qemu-system-aarch64`, found on `PATH`
  (`make QEMU=...` overrides it). `dtc` came with it.
- **Xcode's Swift is 6.4.2,** and it is what a bare `swift` runs. Its toolchain carries no
  Embedded Swift standard library for bare-metal targets, so it cannot build the kernel. Xcode's
  `lldb` is the debugger; it attaches to QEMU's debugger stub.
- **The Swift 6.4.3 source archive,** downloaded with the owner's approval on 2026-12-13:
  `artifacts/downloads/swift-6.4.3-RELEASE.tar.gz` (37 MB, from
  `codeload.github.com/swiftlang/swift/tar.gz/refs/tags/swift-6.4.3-RELEASE`, SHA-256 pinned in
  `Tools/build-concurrency.sh`; git-ignored, kept by `make clean`). Every kernel build needs it,
  even with the runtime already built in `build/concurrency/`: it is an input of the runtime's
  build step. Without it the build stops and names the URL. The script builds the runtime with
  its per-thread state as real thread-local variables: against a copy of its `Threading` headers
  where `SWIFT_THREAD_LOCAL` is `thread_local` (it stops if the original's definition changed),
  and with `-mtp=el1`, so they are found through `TPIDR_EL1`.
- **picolibc 1.8.12, the C library programs in boxes link,** downloaded with the owner's approval
  on 2026-12-13: `artifacts/downloads/picolibc-1.8.12.tar.xz` (3.2 MB, from
  `github.com/picolibc/picolibc/releases/download/1.8.12/`, SHA-256 as the release publishes it,
  pinned in `Tools/build-picolibc.sh`; git-ignored). Every kernel build needs it: the script runs
  picolibc's own CMake build with the toolchain's `clang` into `build/picolibc/`.
- **CMake 4.4.5,** already on the owner's Mac from Homebrew (`/opt/homebrew/bin/cmake`, found on
  `PATH`; `make CMAKE=...` overrides it). Only the picolibc step runs it, with its Makefile
  generator; `ninja` is there too and unused. `meson`, picolibc's other build, is not installed.
- Not installed and not needed: `swiftly`, a separate `lld`, `gdb`, `meson`.
- **Arm's documents,** downloaded by the owner, are in `artifacts/reference/` (git-ignored, never
  committed): the Arm ARM (DDI 0487 M.d), GICv3/v4 (IHI 0069 H.b), GICv2 (IHI 0048 B.b), PSCI
  (DEN 0022 F.b) and SMCCC 1.7 (DEN 0028). `artifacts/reference/text/` holds their text, made
  with `pdftotext -layout`, for searching. `artifacts/reference/devicetree/` holds the
  Devicetree Specification v0.4 (PDF and text) and the Linux bindings for the GIC, the
  architected timer and PSCI. Cite the document, its revision and the section or table.

`make tools` prints the path and version of every tool in use.

Traps:

- **A bare `swift-format` on this Mac is Homebrew's 601.0.0,** which cannot parse `unsafe`
  expressions. Use `make lint`, or the toolchain's binary by its full path.
- **A bare `swift test` uses Xcode's compiler.** It passes today; `make test` is the reference.
- **QEMU's source is the hardware reference for the `virt` machine,** at tag `v11.1.4`: a comment
  cites the file and function that was read. Architectural facts cite Arm's documents in
  `artifacts/reference/`. The QEMU source is not on this Mac: a fact taken from it is checked
  against the running machine where possible, for example by dumping its device tree.

## Build, run and test

Everything goes through the Makefile in the repository root. `build`, `run`, `test`, `debug`,
`lint` and `host` are the contract every agent uses **(default)**; `tools`, `clean` and
`test-build-system` were added with the build.

| Command | What it does |
|---|---|
| `make build` | Builds `build/kernel.elf`: six Embedded Swift modules of the kernel (with `SwiftOS`), one per typed domain, and the assembly files of `Arch` and the program bundle, linked by `Kernel/Arch/aarch64/Boot/kernel.ld`, which includes the platform's `Kernel/Platforms/QEMUVirt/memory-map.ld`. |
| `make run` | Boots the kernel in QEMU with the serial port on the terminal. The kernel prints its banner and the pass marker and powers the machine off, so the command returns. |
| `make test` | Twenty-five steps, stopping at the first failure: the harness self-test, which runs the boot test against a fake QEMU (`Tests/Boot/fake-qemu.sh`) for every outcome it must tell apart; the host tests of `Support`; the check of the hosted seam (`make test-hosted-seam`); the sources in `Tests/Build/Rejected/`, each of which must fail to compile with the error its first line names, those in `Domain/` built as a typed domain is, and the sources in `Tests/Build/Accepted/Domain/`, which must build as one (`make test-fixture`); a headless boot, with the first and last words of `.bss` filled with ones before the CPU starts, that must print the translation line starting at the image's first address, the page line with the frame counts the Makefile computes from the image (`page-line`), the timer line, `SwiftOS: tick 3`, the four lines of the heap's demonstration, the six lines of the threads' demonstration (`SwiftOS: threads: ping 1, pong 1, …`, `… both finished, stacks returned`, `… slept 5 ticks, woke at tick 5 or later`, `… consumer took 1, 2, 3 from the producer`, `… joined` and `… callee-saved registers survived the switch`) and the six of the tasks' (`SwiftOS: tasks: actor counted 1000`, `… group sum 5050`, `… slept 3 ticks`, `… slept 10 ms from three points of a tick`, `… cancelled 41 sleepers` and `… a sleeper woke while the queue stayed full`), the boxes' (`SwiftOS: box first: hello from EL0`, the C boxes' lines, heapedge's heap across a table line, primes' 642-character line, fpstate's registers, the refused writable code, and how each box ended: four faults at the addresses they took, the sandbox's four refusals, the spinner stopped by its parent, the flooder stopped while it waited for room in a console nobody read, within a tick, the twins' rounds and that they ran interleaved, and 300 boxes that gave everything back), greeter's three lines (`SwiftOS: domain greeter: hello from a typed domain: 512 numbers summed to 131328 in 4 tasks`, summed by child tasks into an actor, `… finished`, and that its objects lived in its own heap, all freed by its end, and its jobs ran on its own thread), ping's and pong's nine (`SwiftOS: domain pong: ready for requests: pong pong …`, longer than a console's buffer, written while ping waits for pong, `SwiftOS: domain ping: 1000 round trips with pong over a channel of 4, …`, `… a wait cancelled with its task threw cancelled`, `… a woken sender cancelled before it sent let the next one through`, `… channels sent away inside messages still counted against it: refused after …`, `SwiftOS: domain pong: answered 1000 requests on the console ping handed it`, both `… finished`, and that every capability closed, no job was left or woken late, and the task ping left waiting was forgotten with its heap), the contained faults' seven (`SwiftOS: domain watcher: its channel closed when the domain holding the sender faulted`, `SwiftOS: domain overflow: stopped by a fault: a run-time check failed at 0x…`, the same for `index`, `… recursion: stopped by a fault: its stack overflowed at 0x…`, `… hog: stopped by a fault: its heap ran out, asking for …`, `… watcher: finished`, and `SwiftOS: domains: 200 faulted in turn; every page frame, heap byte, thread stack and capability came back, and no task leaked into another thread`, each faulter first leaving a task waiting to send on a full channel), the supervised domains' nine (`SwiftOS: domain spinner: life 1 stopped by its parent`, `… spun without awaiting for ticks, while other domains ran their jobs beside it`, `SwiftOS: domain client: asked the counter 10 times, got 10 answers across 1 restart`, `SwiftOS: domain counter: life 1 stopped by a fault: a run-time check failed at 0x…`, `… life 2 finished`, `SwiftOS: domain client: life 1 finished`, `SwiftOS: domain crasher: life 4 stopped by a fault: …`, `… its supervisor gave up after 3 restarts in 100 ticks`, and `SwiftOS: domains under supervision: every capability and thread stack came back`) and `SwiftOS: BOOT PASS`, print no panic, and take no exception but at least three timer interrupts, each returned from, and then its power-off call, apart from the box's own exceptions at EL0, which the check sets aside after finding a supervisor call among them (`--boxes`), the typed domains' contained faults at EL1, breakpoints and data aborts, exactly as many as `DOMAIN_CPU_FAULTS` in the Makefile says (`--domain-faults`), and up to one more return from EL1 to EL1 per return to `arch_preempted`, a typed domain preempted (`--preemption-point`); the same boot on QEMU's `max` CPU (`make test-boot-max`); a kernel built to panic, which must tick three times, then panic with the reason `deliberate panic for the boot test` and power off; a kernel built to halt, which must hang after its banner line without the pass marker, a panic or any exception; a kernel built to fail a run-time check, and five built to take each fault the kernel's mappings make (a read of the closed upper half, a read near address zero, a write to code, a branch to data, a push below the boot stack), which must each print the panic line of that fault with its exact syndrome, take that one exception and power off (`make test-trap`, `test-fault`, `test-fault-null`, `test-fault-write`, `test-fault-execute`, `test-fault-overflow`); a kernel built to recurse without end on a thread's stack after the demonstrations, which must take the timer's interrupts, then panic with `overflow of a thread's stack` at an address in the guard of slot 2 of the thread-stack region, and power off (`make test-thread-overflow`); a kernel built to fail a run-time check in the kernel code that writes a typed domain's line, which must panic with that trap at that line, not end the domain, and power off (`make test-domain-kernel-trap`); a kernel built to call `Scheduler.yield()` from a task, which must panic with `a task cannot block or switch its thread` in `Scheduler.swift` and power off (`make test-task-switch`); a kernel built to hold every thread stack it can make after the demonstrations and start three typed domains then, one without a stack for its thread, one without one for its own code and one whose supervisor has none, which must each end `not started: …`, give back every thread stack and capability, and power off (`make test-stack-starvation`); the normal kernel booted with 256 MiB, which must print the larger memory range the device tree gives and its page line (`make test-memory`); a kernel built to claim the console's node twice, which must panic with `the device tree has no such device` (`make test-second-owner`); the normal kernel on a machine with a GICv3, which must print its memory line and then panic with the same reason, since it has no driver for that controller (`make test-other-controller`); a kernel built to allocate before the heap exists and one whose interrupt handler allocates, which must panic with `allocation before the kernel heap exists` and `allocation in exception context` (`make test-early-allocation`, `test-interrupt-allocation`); a check of the kernel's disassembly that `_start`, the only code that runs with translation off, holds no exclusive access and no atomic memory instruction, and that the rest of the image holds some (`make test-boot-stub-exclusives`); last, a walk of the kernel's call graph from the vector table's two routines that must reach neither `posix_memalign` nor `free`, nor the scheduler (`arch_switch_context` and every function of `Scheduler`, `Event`, `KernelThread`, `RunQueue` and `WaitQueue`), nor the executor (every function of `KernelExecutor`, `KernelClock` and `TaskSleepers`, and the runtime's `swift_task…`, `swift_job…`, `swift_continuation…` and `swift_asyncLet…`), nor a call through a register (`make test-exception-paths`, `Tests/Build/exception-paths.sh`). |
| `make debug` | Starts QEMU halted at reset with its debugger stub on `localhost:1234` (`GDB_PORT`) and prints the `lldb` command that attaches, loads the image at its link addresses and stops at `kernelMain`. |
| `make lint` | The toolchain's `swift-format lint --strict`, then `Tests/Lint/source-checks.sh`: which layer imports what, bottom-layer names in `Core`, who may take the boot authority, who may make MMIO registers, the single owners of the two hard-coded addresses, who may name `Platform.`, which files may say `unsafe`, that the two copies of QEMU's machine flags agree, banned words, file length. |
| `make tools` | Prints the path and version of every tool in use. Installs nothing. |
| `make clean` | Removes `build/` and `.build/` beside the Makefile, wherever make was started. It refuses a `BUILD_DIR` that is not `build` or a relative path below it. |
| `make test-build-system` | Checks the build itself in a scratch copy of the tree: an up-to-date tree builds nothing, a deleted, added or restored source and a changed flag rebuild, a deleted concurrency module rebuilds the runtime, an edit to a box's program reaches the bundle and the link, and `clean` refuses what it must. Not part of `make test`, because it builds the kernel several times. |
| `make concurrency` | Builds Swift's embedded concurrency runtime for the kernel's target into `build/concurrency/`, from the source archive (see Toolchain), with `Tools/build-concurrency.sh`: the `_Concurrency` module and `libswift_Concurrency.a`. Every kernel build does it first, as a recorded build step, when the archive, the script, the toolchain or the SDK changed, or the library or the module is missing. |
| `make picolibc` | Builds picolibc, the C library of the programs in `Programs/standard/`, into `build/picolibc/` from its source archive (see Toolchain), with `Tools/build-picolibc.sh` and CMake: `libc.a` and its headers. Every kernel build does it, as a recorded build step, when the archive, the script or the toolchain changed, or the library is missing. |
| `make test-hosted-seam` | Checks invariant 15: builds `Support`, `Platform`, `Drivers`, `SwiftOS`, the domains and `Core` for `arm64-apple-macos26`, as Embedded Swift with the kernel's flags, against the stub `Arch` in `Kernel/Arch/host-stub`, into `build/hosted-seam/`, with `Tests/Build/hosted-seam.sh`. Objects only: nothing is linked or run. `docs/HOSTED_SEAM.md` sorts the interface by whether its meaning carries to a Mac. |
| `make host` | Not defined until the hosted track. |

A boot test leaves its logs in `build/boot-test/<name>/`, named after its target without `test-` (`pass` for `test-boot`): `serial.log`
(what the kernel printed), `qemu.log` (every exception the CPU took) and `qemu-stderr.log`. To run
one by hand: `sh Tests/Boot/boot-test.sh --expect pass --timeout 10 build/kernel.elf <output dir>`.
The script's header lists its other options, `--expect-reason`, `--expect-line-start` (repeatable)
and `--qemu-arg` (repeatable, appended to QEMU's command line).

Traps:

- **Allocation is legal only in thread context after `KernelHeap.start`.** Classes, arrays,
  dictionaries and escaping closures allocate, and so does an option-set array literal such as
  `[.portEnabled, .transmitEnabled]` (combine options with `union`). Before the heap exists the
  hook panics with `allocation before the kernel heap exists`; in an interrupt, a fault or a panic
  with `allocation in exception context` (or `memory freed in exception context`). Early boot and
  the interrupt path therefore allocate nothing, and `make test-exception-paths` proves it for the
  interrupt and fault paths at build time. A lazily initialized global in a handler fails that
  check too: `swift_once` calls through a register.
- **The runtime allocates through C names.** In 6.4.3 it calls `posix_memalign` and `free`, and
  `arc4random_buf` for a hash seed, by name from code compiled apart; the toolchain's
  `_swift_alignedAllocate` names are not called. `KernelHeap.swift` defines the three. A
  `Dictionary` of `Int` keys did not need the seed: the linker drops `arc4random_buf` from today's
  image. If a toolchain switches names, the link fails with the new name undefined.
- **Swift Testing's macros cannot take a noncopyable value.** `#expect(heap.statistics == …)` or
  `#require(heap.allocate(…))` on a `~Copyable` heap does not compile ("requires that 'Heap'
  conform to 'Copyable'"). Read the value into a copyable local, or through a small helper, first.
  The same goes for a mutating call: `#expect(queue.signal() == nil)` does not compile ("cannot use
  mutating member on immutable value"); call it into a local, then check the local.
- **The toolchain ships an embedded standard library for macOS** (`arm64-apple-macos`, with
  `_Concurrency`, `Synchronization` and `_Volatile`), so `make test-hosted-seam` builds Embedded
  Swift for the host with nothing downloaded; the SDK is Xcode's, which `xcrun` names.
- **The toolchain ships no concurrency for this target.** No `_Concurrency` module or runtime
  for `aarch64-none-none-elf` (swiftlang/swift#89835: the stdlib's CMake filters target names for
  `arm64`). The build makes both from the 6.4.3 sources (`make concurrency`); code that uses them
  needs `import _Concurrency` written out, since the compiler's implicit import looks only in the
  toolchain. `Task.sleep` and the clocks are unavailable in Embedded Swift: kernel code sleeps a task
  with `KernelClock.sleep(ticks:)`, or `Task.sleep(for:)`, the kernel's extension over it, which
  keeps a deadline on the system counter. The C++ half compiles against the macOS SDK's libc++ and C headers with `__arm64__`
  defined, as the toolchain's build does for its other non-Darwin targets; that is why the archive
  asks for `_fputs` and `__stderrp`, Darwin's names, on its error paths.
- **Unsafe code must be marked.** `-strict-memory-safety` is an error. An unsafe operation needs
  the `unsafe` keyword and a comment saying what makes it valid, and `make lint` refuses the word
  in code outside the files `UNSAFE_FILES` in `Tests/Lint/source-checks.sh` lists. In `Arch`,
  `IdentityTableMemory.swift` is the one file that turns a table's physical address into a
  pointer.
- **An import across the layers does not build.** Each module is compiled with only the modules
  it may import on its search path, so the error is "no such module".
- **All Swift code is generated in `Core`'s compile step.** `Support`, `Arch` and `Drivers` are
  only emitted as modules first. An error in their code can therefore appear while `Core`
  compiles, and a flag applies to every module and to the standard library.
- **No Swift runs with translation off.** `_start` turns on translation and both caches before
  `kernelMain`, so every `Atomic` operation works: exclusive pairs and atomic memory instructions
  are guaranteed on Normal, Write-Back, Shareable memory (Arm ARM B2.12.2), which all of the
  kernel's RAM is. Only `_start` must hold none; `make test-boot-stub-exclusives` checks it.
- **No console before `Machine.prepareEarlyConsole()`.** `boot.S` maps only the kernel's own
  memory. The first statement of `kernelMain` maps the early console's page; a panic before it
  faults again inside the fault path and ends as a hang.
- **Nothing is mapped that nobody claimed.** A device's registers are mapped when its driver
  takes them (`Device.takeRegisters(_:mappingInto:)`); a stray access to any other address,
  `0x0` included, panics with `read of unmapped memory` or `write to unmapped memory`.
- **The kernel stays below bit 63.** Embedded Swift 6.4.3 treats an object whose address has bit
  63 set as immortal: retain and release do nothing and copy-on-write breaks. That is why the
  kernel runs in the lower half at virtual = physical, and why any Swift program's heap must lie
  below bit 63 (owner, 2026-12-12).
- **A struct that stores an unsafe pointer must say `@safe` or `@unsafe`** under
  `-strict-memory-safety` ("has storage involving unsafe types" otherwise). `@safe` says it keeps
  the pointer to itself, as `PageFrameAllocator` does.
- **`discard self` in a public `~Copyable` type needs `@frozen`.** `PageFrameRun` and
  `BootAuthority` both are. A run's `deinit` traps, so it must be given back (`free`) or given up
  (`relinquish`, internal to `Support`); the host tests return frames as plain ranges through the
  allocator's internal `free(frames:)`.
- **Swift's `Array` cannot hold a `~Copyable` element** in 6.4.3, and a tuple cannot either. Keep
  noncopyable values in named stored properties, or as plain values (a range) in the tests.
- **A `@c` function in a library module that only assembly calls is not emitted.** Embedded Swift
  generates code in `Core`'s step for what `Core` references, so `ld.lld` reports an undefined
  symbol. Entry points the assembly calls live in `Core`, or are called from `kernelMain`.
- **The host tests need macOS 26,** the first whose standard library has `InlineArray`, which
  the thread-stack region's bitmap is; `Synchronization`'s `Atomic` is older.
- **Threads are cooperative.** A thread keeps the CPU until it calls `Scheduler.yield()`,
  `sleep(ticks:)` or `exit()`, waits on an `Event` or joins a thread; a loop that waits without
  any of those starves every other thread, though interrupts still arrive. When nobody is ready
  the idle thread runs `wfi`, so a sleeper may wake one tick late. `Scheduler` panics in exception
  context, and no Swift code outside it switches threads (`make lint`). A thread ends by returning
  from its body: `Scheduler.exit()` is private, since a call from inside a body would skip the
  body's releases and `defer`s (`Tests/Build/Rejected/Core/`). Do not hold a reference to
  a thread across a switch in new scheduler code: on a thread that finishes, it stays on the dead
  stack for ever, so the object leaks.
- **Tasks run on one kernel thread, and must not block or switch it.** `KernelExecutor` runs every
  job on its thread, sixteen at a time, then yields. In a task's code `Scheduler.yield`, `sleep`
  (zero ticks too), `Event.wait` and `join` panic ("a task cannot block or switch its thread"): a
  task waits and gives way with `await`, and sleeps with `KernelClock`. A task that computes for long without an `await` holds every other task and
  thread back, as a thread that never yields does.
- **Unaligned accesses are allowed to RAM, not to registers.** `SCTLR_EL1.A` is 0 and the
  kernel's RAM is Normal memory, so the compiler may emit unaligned loads and `-mstrict-align` is
  gone. Device memory still faults on one; `Register` refuses an unaligned register.
- **The kernel is linked at `0x4020_0000`, 2 MiB above the start of RAM.** QEMU writes a 1 MiB
  device tree at the start of RAM and silently leaves it out when the kernel starts lower. The
  platform's `memory-map.ld` asserts the distance.
- **Every allocated input section needs a rule in `kernel.ld`.** The linker puts an unplaced one
  where its own heuristics choose, which can be before `.text`, moving the entry point. The script
  asserts that `_start` is the first byte.
- **A fault prints an address, not a source line.** A CPU fault or a Swift trap (a failed
  `precondition`, an integer overflow) prints `SwiftOS: PANIC: <reason>: ... pc 0x…, syndrome
  0x…` and powers off. `llvm-symbolizer --obj=<absolute path to kernel.elf> <pc>`, in the
  toolchain's `usr/bin`, names the function and the line. A fault before `_start` installs the
  vector table, or a second fault while one is reported, still ends as `hang`; the first `Taking
  exception` line in `qemu.log` names the cause.
- **lldb must be told where the image sits.** After `gdb-remote`, run
  `target modules load --file <absolute path to kernel.elf> --slide 0`; without it a breakpoint by
  name resolves and never stops. `breakpoint set -n kernelMain -K false` then stops on the first
  instruction, before the prologue, where `sp` still equals `__stack_top`. `--file` takes an
  absolute path or the bare file name, not a relative path. `make debug` prints all of it.
- **The pass marker and the panic prefix exist twice:** as constants in `KernelMain.swift` and
  `Panic.swift`, and in `Tests/Boot/boot-test.sh`. Change both together. The deliberate panic's
  reason and the start of the banner line exist twice too: in `KernelMain.swift` and in the
  Makefile (`SELFTEST_PANIC_REASON`, `BANNER_LINE_START`), and so do the memory lines and the
  second owner's reason (`BOOT_MEMORY_LINE`, `LARGER_MEMORY_LINE` against `KernelMain.swift`;
  `SECOND_OWNER_PANIC_REASON` against `DiscoveryError.swift`), and the tick lines
  (`TICK_INTERRUPTS`, `TIMER_LINE_START`, `LAST_TICK_LINE` against `KernelMain.swift`; the timer
  line also holds the timer's interrupt ID, 27, from QEMU's device tree). So do the fault lines the trap and fault
  tests require: the reasons in `Exceptions/Fault.swift`, the half line in `KernelMain.swift` and
  the deliberate faults' addresses in `Machine.swift` must match `Tests/Boot/check-fault.sh`,
  which also holds each fault's observed syndrome. It compares both diagnoses with QEMU and the
  ELF. The upper-half read starts with an unusable SP. The translation line's start exists in
  `KernelMain.swift` and the Makefile (`TRANSLATION_LINE_START`).
- **Each build step checks the command and input contents.** `Tools/build-step.sh` records
  the arguments, SHA-256 digests and a generation beside each successful output in `.inputs`.
  Dependents also check that record. This catches edits within one second on GNU Make 3.81,
  additions, deletions and flag changes. A failed step invalidates its record before running.
  `make -B` forces every step. `make -n` lists the checks even on an up-to-date tree.
  `make test-build-system` exercises incremental builds and refuses clean paths through symlinks.
- **`BUILD_DIR` comes only from the make command line,** or from `MAKEFLAGS`, which make reads as
  the command line; never from the environment, because `make clean` deletes it. The self-test
  builds set it to `build/selftest-*`. `clean` checks it whichever way it came, and the check is
  `override`, so the command line cannot replace it.
- **The self-test kernels are compile-time variants** (`-DSELFTEST_PANIC`, `-DSELFTEST_HANG`,
  `-DSELFTEST_TRAP`, `-DSELFTEST_SECOND_OWNER`, and the fault kernels `-DSELFTEST_FAULT`,
  `_FAULT_NULL`, `_FAULT_WRITE`, `_FAULT_EXECUTE` and `_FAULT_OVERFLOW`, each with
  `-DSELFTEST_DELIBERATE_FAULT` beside it), each built into `build/selftest-<name>`. The kernel reads no `/chosen/bootargs` yet, so nothing is passed to it
  at run time.
- **`make test-fixture` compiles a rejected source only as far as SIL** (`-emit-sil`), against
  the kernel's modules, which it builds first. Ownership errors such as "consumed more than once"
  are found there and not by `-typecheck`. The fixtures under `Rejected/Drivers/` compile inside
  the Drivers module to exercise its file-level access controls.
- **`.gitignore` anchors `/build/` to the root.** Git matches names without regard to case on
  macOS, and an unanchored `build/` hides the sources in `Tests/Build`.

## Repository map

`docs/ARCHITECTURE.md` says where each concern lives. Each layer under `Kernel/` is one Swift
module, so the compiler enforces which way dependencies point **(default)**.

Built:

- `Kernel/Platforms/QEMUVirt` — module `Platform`, imports `Support`. What the kernel assumes
  about the board before it has read the device tree (`Platform.swift`: the early console's
  registers and the firmware conduit), and the board's part of the linker script
  (`memory-map.ld`: where RAM starts, where the loader leaves the device tree, where the kernel
  is linked). `Arch` and `Drivers` import it; `Core` never does.
- `Kernel/Arch/aarch64` — module `Arch`, imports `Support` and `Platform`. Everything that knows
  the CPU.
  - `Boot/`: the linker script's section layout, guard pages and boot table pool, and the entry
    stub, which builds the boot tables and turns translation on.
  - `Exceptions/`: the vector table, the fault path, the decoding of a fault for `panic`, the
    interrupt entry that saves and restores the interrupted code's registers, and the way into a
    box at EL0 and back out (`BoxEntry.S`).
  - `Box/`: a box's address space (`BoxAddressSpace`), its registers while it does not run, the
    run of a box (`Machine.runBox`), the registers a box shares with the kernel
    (`SharedRegisters`), and the bundle of programs linked into the image, from the Makefile's
    `BUNDLED_PROGRAMS`.
  - `Timer/`: the EL1 virtual timer, given the boot authority's timer grant, and the system
    counter as `Machine` reads it.
  - `Machine/`: the public `Machine`, which is all `Core` sees of the CPU, with the exception
    level, the firmware call and the memory map internal to the module, and their assembly.
  - `Memory/`: the kernel's memory as `Core` sees it (`KernelMemory`, `adoptMemory`, the early
    console's mapping, boxes' address spaces and identifiers), the live tables read in place, the
    boot table pool, the start-state audit of the image's protection, and `MappedBytes`, the bytes
    of RAM the kernel reads and fills for a box.
  - `include/`: also `BoxFrame.h`, the box frame's layout, which the assembly and Swift share.
  - `Threads/`: a thread's stack and its context, the switch between threads in assembly
    (`context.S`), which also switches `TPIDR_EL1`, the thread's block of thread-local storage;
    the kernel's per-thread words and the resume point a fault abandons code to (`abandon.S`,
    `Machine+Abandon.swift`); and the check that a call keeps the callee-saved registers
    (`register-check.S`).
  - `Runtime/`: the C symbols the compiler expects.
  - `include/`: the Clang module `ArchAssembly`, which declares the assembly to Swift.
- `Kernel/Arch/host-stub` — a second module `Arch`, for `make test-hosted-seam` only: the public
  interface of `Kernel/Arch/aarch64` that the modules above use, every body a trap, no logic. Lint
  keeps it to names `aarch64` declares.
- `Kernel/Drivers` — module `Drivers`, imports `Support` and `Platform`. The only code that knows MMIO addresses
  and register layouts. `MMIO/` is the fenced register access, with read-only and write-only
  registers; `Discovery/` claims devices from the device tree, each once, and hands out their
  registers and interrupts; `Interrupts/` is the GICv2 driver and the interrupt line; `Serial/` is the PL011, the early console and the console
  handed over to the discovered port.
- `Kernel/SwiftOS` — module `SwiftOS`, imports only `_Concurrency`, which it re-exports. The only
  module a typed domain imports: its capabilities (`Console`, `Sender` and `Receiver`, each a
  slot name the domain cannot forge, since their initializers are `package` and domains are built
  without the kernel's package name), typed channels (`makeChannel`, `Pair`), `Transferable`, which
  a message conforms to and whose witness, which only SwiftOS makes, names the capabilities a
  message carries, `DomainProgram`, which a domain's entry type conforms to, and the package-only
  link to the kernel's services (`KernelServices`, `KernelLink`).
- `Domains` — the typed domains, one folder and one module each, built under the domain rules
  (`Tools/check-domain.sh`) against `SwiftOS` alone, and imported by `Core`, which starts them.
  Today `Greeter`; `Ping` and `Pong`, which talk over channels; `Faulter`, which fails in the way
  its grant names, and `Watcher`, which waits on a faulter's channel.
- `Kernel/Core` — module `Core`, imports `Arch`, `Drivers`, `Support`, `SwiftOS` and the domains. The portable kernel:
  today `Boot/` (the first Swift code, the boot's ticks and the heap's demonstration),
  `Interrupts/` (the interrupt handler, the tick, and whether an exception is being handled),
  `Memory/` (the kernel heap, which also hands out thread stacks and boxes' address spaces, and
  the runtime's three allocation hooks, which send a typed domain's allocations to its arena),
  `Domains/` (the hardware domain, a box: its thread, its calls, its capabilities and its console
  channel; the typed domain: its thread, arena and executor, its own code and the faults contained in it; the slots of every capability, boxes' and typed
  domains', in the registry; channels; and the services SwiftOS calls), `Threads/` (the kernel thread, the scheduler
  and events), `Concurrency/` (the
  executor of Swift's tasks, the clock tasks sleep by, and the C names the concurrency runtime
  calls) and `Panic/`. It alone imports `_Concurrency`.
- `Kernel/Support` — module `Support`, imports nothing from the kernel (only the standard
  library's `Synchronization`). Pure logic with no hardware in it, also built and tested on the
  host: `Authority/` (the boot authority, the one root of every right to touch hardware), `Box/`
  (a box's layout, frame budget, address space identifiers and record of mappings, the trap
  interface's calls and errors, the decoding of a box's exceptions, and the reader of ELF
  executables), `Exchange/` (the slot table, which says who holds each capability, and a channel's
  state: its ring of messages and its waiters),
  `DeviceTree/` (the reader of the flattened device tree), `Formatting/`, `Memory/` (addresses,
  page arithmetic, the device memory mapper, the page frame allocator, the heap), `Threads/` (the
  thread-stack region's slots, the run queue, the events' wait queue and the sleeping tasks' list),
  `Time/` (a span of time in counts of the system counter) and `Translation/` (VMSAv8-64 descriptors and
  tables as pure logic).
- `Programs` — the programs boxes run, built apart from the kernel and carried in its image:
  `box.ld`, their linker script, `include/Trap.h`, the trap interface's numbers and its C
  functions, `runtime/`, the `_start` of C programs with no library, one assembly or C file per
  program, `libc/`, the port of picolibc to the trap interface, and `standard/`, the programs on
  it.
- `Tests/SupportTests` — host unit tests, in folders that mirror `Kernel/Support`.
- `Tests/Boot` — the boot test: runs QEMU under a timeout and classifies the outcome; its
  self-test and the fake QEMU it runs against.
- `Tests/Build` — `Rejected/`, sources that must fail to compile with the kernel's flags, each
  for the reason its first line names, `Rejected/Domain/` those that must fail as a typed domain,
  and `Accepted/Domain/`, sources that must build as one; `exception-paths.sh`, the call-graph check of the exception
  handlers; `hosted-seam.sh`, the build of everything above `Arch` for macOS; and the test of the
  build itself.
- `Tests/Lint` — the source checks `make lint` runs.
- `Tools` — `build-step.sh`, which runs one build step only when its command or the contents of
  its inputs changed; `build-concurrency.sh`, which builds the embedded concurrency runtime;
  `build-picolibc.sh`, which builds the C library; `check-domain.sh`, the domain rules, run before
  a typed domain is compiled.
- `Makefile` — the build, and every entry point above.
- `Package.swift` — the host tests only. The kernel is not a package product.
- `build/`, `.build/` — build output and boot-test logs; git-ignored.
- `artifacts/` — design specs, logs and scratch output; git-ignored.

Planned **(default)**:

- `Kernel/Arch/host` — the hosted implementation of the interface `Arch` gives `Core`.
- `Host` — the macOS application the hosted system runs in, and the host drivers (file as disk,
  window as console and display, Metal). With `Kernel/Arch/host`, the only code that may import
  macOS modules.
- `System` — services that run as typed domains above the kernel: storage, display, network.
- `Personalities` — the POSIX layer and the C library port.
- `Products` — composition roots: one per product, saying what starts with which capabilities.

## Stable invariants

Rules 1–10 are **(default)**: engineering rules for a kernel, proposed before any code existed.
Rules 11–15 follow from the concept the owner approved on 2026-12-11 (`docs/VISION.md`). Change
them here when the owner or the code says otherwise.

1. **Dependencies point down.** `Core` never reads a system register or an MMIO address; it calls
   `Arch` and `Drivers`. `Support` imports nothing from the kernel. `Platform` imports only
   `Support`, and `Core` never imports `Platform`. `SwiftOS` imports only `_Concurrency`; a typed
   domain imports only `SwiftOS`, and only `Core` imports the domains. Each layer is a Swift module
   compiled with only the modules it may import on its search path, and `make lint` checks the
   imports and the bottom-layer names `Core` must not use.
2. **Embedded Swift only.** Nothing that needs the Swift runtime, Foundation or reflection. The C
   symbols the compiler expects (`memcpy`, `memset`, the allocation hooks) are provided in one
   place, each with a comment saying who calls it.
3. **No heap before the heap.** Code that runs before `KernelHeap.start` uses no classes, arrays,
   strings that allocate or escaping closures. It is marked `Context: Early boot`; an allocation
   there panics, and the normal boot test runs that whole path on every boot.
4. **Interrupt context is bounded.** A handler never allocates, never blocks and takes no lock that
   thread context holds with interrupts enabled. It touches no thread: the scheduler runs only in
   thread context and reads what handlers publish through atomics, and so does the executor of
   Swift's tasks: no job runs in a handler. The heap's hooks, the scheduler and the executor panic
   in exception context, and `make test-exception-paths` checks the handlers' call graph at build
   time.
5. **Unsafe is fenced.** Raw pointers and volatile MMIO access live in small named types; the rest
   of the kernel uses their safe API. Every unsafe use says what makes it valid. The kernel is
   compiled with `-strict-memory-safety` as an error, so an unsafe operation that is not marked
   `unsafe` does not compile, and `make lint` lists the files that may contain `unsafe`.
6. **One owner per resource.** Page frames, address spaces and handles are `~Copyable` where the
   language allows, so a resource cannot be duplicated or leaked by accident.
7. **Hardware facts are named and cited.** Addresses, register offsets, bit fields and magic values
   are named constants with a comment naming the source (the Arm ARM section, the device's
   datasheet, QEMU's device tree). Never a bare literal, never a value recalled from memory without
   checking the source.
8. **The memory map has one owner.** The linker script (`kernel.ld` and the platform's
   `memory-map.ld`) and one Swift file, `MemoryMap.swift`, define where the kernel, its stacks, the
   thread-stack region and its mappings live; nothing else hard-codes an address.
9. **A hang is a failure.** Every QEMU run in a test has a timeout. Success is an explicit marker on
   the serial port; a missing marker fails the test. A kernel panic prints its reason and powers
   QEMU off, so a failing boot ends instead of hanging.
10. **Pure logic is tested on the host.** Anything in `Support` has unit tests that run on macOS
    with `swift test`, without QEMU.
11. **Hardware is discovered, not assumed.** A driver takes its registers and its interrupts
    from the device tree, by claiming the node its `compatible` string matches, and each node is
    claimed once. Rule 7 still covers what the device tree does not carry (register offsets, bit
    fields). The only exceptions are what the kernel needs before and while it reads the device
    tree, and they live in one directory, `Kernel/Platforms/<board>`: the early console's
    registers and the conduit of the firmware's power-off call, as named constants that cite the
    board's source, used only until the device tree has given the real value; and where RAM starts
    and where the loader leaves the device tree, in the board's part of the linker script, because
    the kernel has to be linked at an address before it can read anything (owner, 2026-12-12;
    wording of M1 confirmed the same day).
12. **No user interface and no product policy in the kernel.** Windows, input and the shell are
    ordinary domains; what a product starts is decided by its composition root, not by kernel code.
13. **Authority is a capability.** New interfaces take the right to do something as a value handed
    in by the caller. No global namespace, no "current user", no lookup by name that anyone may
    call.
14. **Unchecked code runs in a hardware domain.** C, C++ and any Swift that uses unsafe constructs
    outside the kernel's own fenced types never share the kernel's address space. A box runs at
    EL0 in a tree of its own, from 512 GiB (owner, 2026-12-13): the kernel's mappings are in it
    but EL1-only, never executable at EL0 and global; the box's are reachable at EL0, never
    executable at EL1 and tagged with its address space identifier. `TTBR0_EL1` names the box's
    tree whenever the CPU enters EL0. The kernel reads and writes a box's memory only by the page
    frames its own record says back the range, never through the box's addresses. What a box sets
    at EL0 of the CPU's own state, `FPCR`, `FPSR` and `TPIDR_EL0`, goes back to the kernel's values
    whenever the box stops. A mapping into a box is checked whole before anything is written, and
    a refusal changes nothing.
15. **One source above the bottom layer.** Everything above `Arch` and the drivers builds unchanged
    for bare metal and for the hosted application. It imports no macOS module and has no
    conditional compilation on the host system; the bare-metal build, where those modules do not
    exist, is what enforces this, and `make test-hosted-seam` builds it for macOS against a stub of
    the machine's interface. The host layer stays thin: it adapts macOS to the bottom layer's
    interface and holds no system logic. A feature is done when it works on a machine, not only
    hosted.
16. **What a typed domain is built from.** Its module passes the domain rules
    (`Tools/check-domain.sh`: no `unsafe` in any form, no attribute but a few safe ones, no import
    but `SwiftOS`, no global or static constant but a literal), sees no kernel module but `SwiftOS`,
    and is never built with the kernel's package name, so it cannot forge a capability or reach the
    kernel's link. The compiler does the rest: strict memory safety, Swift 6's checks of shared
    state, `~Copyable` capabilities (owner, 2026-12-13, M5).
17. **What lives in a typed domain's arena.** A domain's own objects, tasks and actors live in its
    arena, a heap over one run of page frames: on its thread, its own code, at kernel depth 0 with
    the thread's heap word naming the arena, allocates there, and every kernel entry a domain
    reaches raises the depth (`TypedDomain.asKernel`). A block is freed into the arena that holds
    it. Its jobs run only on its thread: the executor gives a job whose task or actor lies in an
    arena to that domain. Nothing outside the domain points into the arena: a domain's waiting
    tasks are dropped from every channel when it ends, before its arena is freed whole. And no
    message box is ever in a domain's frame, where an end would leak it: the kernel boxes a message
    on its own heap only as the channel takes it, and moves it out of the box for the receiver.
18. **Who holds a right.** Every capability, a box's handle or a typed domain's `Console`, `Sender`
    or `Receiver`, is a slot in one table (`DomainRegistry`), which records what it reaches and who
    holds it: a domain or the kernel. An operation finds only the slots its caller holds, and a
    closed slot's name never finds a later one (its generation moves on). Sending a message moves
    the slots it carries to the kernel, receiving it moves them to the receiver, and a domain's end
    closes all it holds (owner, 2026-12-13, M5). A slot is charged to whoever minted it until it
    closes, wherever it travels, and a domain may be charged at most 64, so what the kernel holds
    for a domain is bounded (owner, 2026-12-14, M5).
19. **What a typed domain's fault ends.** A failed run-time check or an overflow of its stack in a
    domain's own code, or its arena running out, ends that domain alone: its job is abandoned to the
    resume point its thread saved, and the domain ends as any end does. A fault in kernel code, one
    a domain called included, and any fault taken while an exception was being handled stop the
    kernel: only a fault through vector 0, from code on `SP_EL0`, can end a domain. So no frame
    between the resume point and the domain's code holds a counted reference, and every kernel entry
    raises the depth before it changes kernel state **(default)**.
20. **What a tick preempts, and what a restart keeps.** A tick preempts only a typed domain's own
    code inside a job; its thread then yields as kernel code, at a raised depth, so kernel code, a
    domain's kernel entries included, is never preempted and the kernel's hand-kept disciplines
    hold. Own code never switches its thread itself (`Scheduler.requireMaySwitch()`). Own code that
    changes shared state does it with interrupts masked (an arena's changes), or the kernel checks
    again when it registers (a channel wait). A stop is for good. A restarted domain keeps its
    holder, and the slots its grant held at its first start are lent to every life and closed only
    when it is dismissed; whatever else a life held closes at that life's end **(default)**.
21. **Which stack a typed domain's code runs on.** Its own code runs on a stack of its own,
    through `SP_EL0`, taken for each life from the thread-stack region; the kernel's code runs on
    the thread's stack, through `SP_EL1`. An exception selects `SP_EL1`, and every kernel entry
    (`TypedDomain.asKernel`) switches to it before it raises the depth, so a domain that fills its
    stack faults alone, whatever it calls next. `SP_EL0` comes back at every return to own code,
    from the interrupt frame or the kernel-stack call, and is not part of a context switch (owner,
    2026-12-14, M5).

## Milestones

The order is **(default)**; it follows what each step needs from the one before. M0–M3 are the same
for any kernel; the concept in `docs/VISION.md` starts to shape the work at M4. M0–M3 are done
(owner, 2026-12-13); M4 is done, with the fixes of its audit.

- **M0 Boot (done):** toolchain, build, QEMU launch, a boot stub that reaches Swift, a line on the serial
  port, a headless boot test.
- **M1 Exceptions (done):** exception vectors, faults and Swift traps that print through `panic`, the
  device tree, the interrupt controller, a timer tick.
- **M2 Memory (done):** page-frame allocator, page tables and the MMU, a kernel heap (classes and
  collections work from here on). Built: stage 1, translation on, with devices mapped when
  claimed; stage 2, page frames; stage 3, the kernel heap.
- **M3 Threads (done):** kernel threads, context switch, a scheduler that serves as the executor for Swift
  concurrency, sleeping and waking. Built: stage 1, threads that take turns, with guarded stacks
  and the switch; stage 2, sleeping, events, joining and the idle thread; stage 3a, the embedded
  concurrency runtime built from source; stage 3b, the kernel's executor for Swift's tasks, on a
  kernel thread, and tasks that sleep by ticks.
- **M4 Hardware domains (done):** unprivileged code behind its own page tables, the trap interface, a
  program loader, a ported C library; a C program runs in its box. Built: stage 1, a box at EL0 in
  an address space of its own, the trap interface's `write` and `exit`, and a console capability;
  stage 2, faults contained, refusals, a box preempted and stopped, two boxes at once, and every
  resource back after hundreds; stage 3, the ELF loader, a heap that grows, and C programs with no
  library; stage 4, picolibc built from source and ported over the trap interface, with a program
  on `printf`, `malloc` and `qsort`. The audit's fixes: the kernel keeps its own `FPCR`, `FPSR`
  and `TPIDR_EL0` across boxes, a box mapping is whole or nothing, and the bundled programs come
  from one list.
- **M5 Typed domains:** Swift modules isolated by the type system, capabilities as values, typed
  channels, supervision and restart. Built: stage 1, a typed domain runs: `SwiftOS`, the domain
  rules, a domain's thread, arena and executor, and `Greeter`, which sums in child tasks and writes
  through its console; stage 2, typed channels and moving capabilities: one slot table for boxes
  and typed domains, `Sender`, `Receiver` and `Transferable`, waits that are suspensions a task's
  cancellation ends, and `Ping` and `Pong`, which hand on a console and make 1000 round trips;
  a box stopped while it waits in a console write ends at once; stage 3, a fault ends only its
  domain: per-thread storage through `TPIDR_EL1`, the runtime's state per thread, a resume point
  each job runs under, failed checks, stack overflows and a full arena contained, and 200
  faulting domains that give everything back; stage 4, preemption, stop and restart: a tick
  preempts a domain's own code at the interrupt's return, a domain can be stopped between jobs, at
  a preemption or in a console write, a restarted domain keeps the slots its grant lent it, and a
  supervisor restarts a faulted domain within a budget and gives up past it; then a domain's own
  code on a stack of its own (`SP_EL0`), so that one recursing to its guard and calling the kernel
  faults alone.
- **M6 Devices:** virtio block and storage, a framebuffer and a compositor.
- **M7 Personalities and products:** POSIX processes, then Linux binaries; a second product
  composed from the same tree.

**Hosted track** (owner, 2026-12-11; its timing is **(default)**): it starts after M3, when the
bottom layer's interface covers memory, time and threads; with M3 done, it can start. Its first step is the system up to the
scheduler running in a Mac application with a console window. From then on every milestone above
the bottom layer runs both on a machine and hosted.

## Change checklist

Add or update a test when touching the boot path, the memory map, page tables, the allocators, the
context switch, exception entry and return, or any `Support` logic. A change to anything the CPU
executes before Swift starts, or to the linker script, needs a headless boot run, not only a build.

Preserve unrelated working-tree changes. Build output goes to `build/` and `.build/`; design specs,
logs and scratch files go under `artifacts/` or the system temp directory. Delete the scratch
copies of the repository, builds and logs you made when your task ends; keep only what your report
points to.

Code, comments, symbols, file names and commits are English. Conversation with the owner may be
Russian. `docs/CODE_STYLE.md` applies to all code here, with a section for assembly, linker scripts
and Makefiles.
