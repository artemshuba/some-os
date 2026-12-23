# Known pitfalls

These notes cover behavior that is easy to miss when reading the source.
Review the relevant sections before changing the build or the kernel.

## Tools and references

- **Formatter compatibility.** Homebrew's `swift-format` 601.0.0 cannot parse `unsafe`
  expressions. Use `make lint` or invoke the pinned toolchain's binary by its full path.
- **Compiler selection.** A bare `swift test` may use Xcode's compiler. Use `make test-host`
  to reproduce the project's host test configuration.
- **Hardware references.** For QEMU's `virt` machine, cite the source file and function
  at tag `v11.1.4`. Check behavior against the running machine where possible, for example
  by dumping its device tree. For architectural details, cite the Arm manuals listed in
  [Toolchain](TOOLCHAIN.md).
- **The toolchain ships an embedded standard library for macOS** (`arm64-apple-macos`, with
  `_Concurrency`, `Synchronization` and `_Volatile`), so `make test-hosted-seam` builds Embedded
  Swift for the host with nothing downloaded; the SDK is Xcode's, which `xcrun` names.
- **The toolchain ships no concurrency for this target.** No `_Concurrency` module or runtime
  for `aarch64-none-none-elf` (swiftlang/swift#89835: the stdlib's CMake filters target names for
  `arm64`). The build makes both from the 6.4.3 sources (`make concurrency`); code that uses them
  needs `import _Concurrency` written out, since the compiler's implicit import looks only in the
  toolchain. `Task.sleep` and the clocks are unavailable in Embedded Swift: kernel code sleeps a
  task with `KernelClock.sleep(ticks:)`, or `Task.sleep(for:)`, the kernel's extension over it,
  which keeps a deadline on the system counter. The C++ half compiles against the macOS SDK's
  libc++ and C headers with `__arm64__` defined, as the toolchain's build does for its other
  non-Darwin targets; that is why the archive asks for `_fputs` and `__stderrp`, Darwin's names, on
  its error paths.
- **QEMU's virtio MMIO slots speak the legacy transport by default** (`info qtree` shows
  `force-legacy = true` on `virt`'s 32 slots): `Version` reads 1, and a modern driver must ignore
  the device. The machine flags say `-global virtio-mmio.force-legacy=false`.
- **QEMU's virtio-rng fills a buffer before the kernel asks for it back,** so a driver that waits
  for its interrupt never waits (measured: no arming in three fills). The machine flags slow it to
  one 4 KiB page every 10 ms (`max-bytes=4096,period=10`), so the wait is exercised.
- **QEMU puts the first virtio `-device` in the highest slot, and the device tree lists the slots
  by ascending address** (11.1.4, measured: flags rng, block, GPU give rng `0x0a003e00`, block
  `0x0a003c00`, GPU `0x0a003a00`; reversed, the addresses swap). So the order of the flags decides
  which device a scan meets first. A search that claims slots until it finds one type leaves every
  slot it passed claimed, so a second search could never find a device in them: the kernel finds
  every device in one pass (`VirtioInventory`), and reports where each sits.
- **QEMU's `null-co` block driver needs no file:**
  `-blockdev driver=null-co,node-name=disk,size=…,read-zeroes=on` gives a virtio block device of that size that reads zeros and drops what is written, so the
  boot test needs no disk image until a stage writes and reads back.
- **QEMU's block device offers `VIRTIO_BLK_F_FLUSH` whatever `write-cache=off` says,** until
  `config-wce=off` goes with it: `-device virtio-blk-device,drive=disk,config-wce=off,write-cache=off`
  is a disk without it. One that never offers it may lose what it answered; one that does, and is not
  asked for it, may not (virtio 1.3, 5.2.6.2).
- **Embedded Swift allows `discard self` only in a `@frozen` type,** and a frozen type's stored
  properties must be of `@usableFromInline` or public types: `PageBuffer` is frozen and
  `SlotName` usable from inline for `chainEntry()`. Converting an array of a non-optional type to
  an array of its optional casts at run time, which Embedded Swift cannot: `map` it.
- **The host tests need macOS 26,** the first whose standard library has `InlineArray`, which
  the thread-stack region's bitmap is; `Synchronization`'s `Atomic` is older.

- **Optimization flags of a target break a clean `swift build`.** With `-whole-module-optimization` in its
  `unsafeFlags` the compiler writes one dependency file for the module, SwiftPM waits for one for each source, and
  the build fails, unless old ones lie in `.build`, which hide it. `make test-host` builds in the release
  configuration with `-enable-testing` instead.

## Firmware boot

- Use the exact `virt,gic-version=2,acpi=off` configuration in `Tools/run-uefi.py`. The
  application requires entry at EL1 and an FDT. Direct QEMU boot and UEFI have different CPU
  state. The latter enables translation and caches, and the measured FDT totalsize is
  0x101000 bytes. Restricting it to the direct boot guarantee of 1 MiB refuses a valid tree.
- The PE preferred address is outside guest RAM. A firmware `ConvertPages` warning for
  0x140000000 can precede a successful relocated entry. Use the actual loader and fixture
  markers to judge boot. The PE relocation cannot fix an absolute pointer inside the
  embedded ELF payload. Keep writable state off that payload.
- Two RW ELF segments in the same page can be valid. Reserve the entire slot and zero it
  once before copying exact byte ranges. Clearing each segment up to a page boundary would
  destroy neighboring data. Never load a direct kernel that expects all RAM to be available.
- EDK II marks the PL031 node disabled. The direct clock demonstration requires it. The
  persistent boot thread only needs the architectural timer, which the tree enables.
- Fragmented firmware maps can exhaust a pool sized for direct boot. Compare the
  partial 2 MiB ranges in the captured map and the `EFI_TEST` table count before changing
  the EFI pool. Treat table exhaustion as a boot error.
- Comparing Swift Strings for commands can pull in Unicode normalization symbols absent in
  the freestanding link. Compare ASCII command bytes with the literal's UTF-8 view.
- VirtIO input device ID 18 also describes pointing devices. Verify the supported key
  bitmap before binding the keyboard. Keep multiple receive buffers posted. A single
  key transition and its synchronization event already need two buffers.
- The EFI disk is a sparse GPT image with no store partition. Never run the storage
  demonstrations on it. Fixed offsets can hit the boot area, and a store that extends to the
  end of the disk would include the backup GPT.

## Debugging

- **A fault prints an address, not a source line.** A CPU fault or a Swift trap (a failed
  `precondition`, an integer overflow) prints `someOS: PANIC: <reason>: ... pc 0x…, syndrome
  0x…` and powers off. `llvm-symbolizer --obj=<absolute path to kernel.elf> <pc>`, in the
  toolchain's `usr/bin`, names the function and the line. A fault before `_start` installs the
  vector table, or a second fault while one is reported, still ends as `hang`; the first `Taking
  exception` line in `qemu.log` names the cause.
- **lldb must be told where the image sits.** After `gdb-remote`, run
  `target modules load --file <absolute path to kernel.elf> --slide 0`; without it a breakpoint by
  name resolves and never stops. `breakpoint set -n kernelMain -K false` then stops on the first
  instruction, before the prologue, where `sp` still equals `__stack_top`. `--file` takes an
  absolute path or the bare file name, not a relative path. `make debug` prints all of it.

## The build

- **An import across the layers does not build.** Each module is compiled with only the modules
  it may import on its search path, so the error is "no such module".
- **All Swift code is generated in `Core`'s compile step.** `Support`, `Arch` and `Drivers` are
  only emitted as modules first. An error in their code can therefore appear while `Core`
  compiles, and a flag applies to every module and to the standard library.
- **A `@c` function in a library module that only assembly calls is not emitted.** Embedded Swift
  generates code in `Core`'s step for what `Core` references, so `ld.lld` reports an undefined
  symbol. Entry points the assembly calls live in `Core`, or are called from `kernelMain`.
- **The runtime allocates through C names.** In 6.4.3 it calls `posix_memalign` and `free`, and
  `arc4random_buf` for a hash seed, by name from code compiled apart; the toolchain's
  `_swift_alignedAllocate` names are not called. `KernelHeap+RuntimeHooks.swift` defines the three, and
  `Runtime/Swift/heap.swift` the first two for a program in a box. A
  `Dictionary` of `Int` keys did not need the seed: the linker drops `arc4random_buf` from today's
  image. If a toolchain switches names, the link fails with the new name undefined.
- **A global can need `swift_once` though its value is all zeroes.** Swift 6.4.3 gives one that holds an
  `InlineArray` a lazy initializer, at `-O` and `-Osize`, whatever the array's size or literal. A
  noncopyable struct that holds a struct of integers got one too, while copyable structs of the same
  integers did not. `check-swift-programs.py` refuses such an initializer for the output buffer, which
  every printed byte would go through. `llvm-nm` shows it as a symbol that ends in `_Wz`.
- **`.swift_modhash` needs a rule in `Runtime/ABI/box.ld` too.** Every Swift object has this allocated
  section. Unplaced, its 16 bytes took a page of their own in `version.elf`.
- **Swift's data has no sections of its own.** Embedded Swift 6.4.3 splits functions with
  `-function-sections` but passes nothing for data to LLVM (`getIRTargetOptions` in
  `lib/IRGen/IRGen.cpp`), and `-Xllvm -data-sections` does not reach it. A program keeps the
  metadata of every class compiled with it once it uses any class: the 148 bytes of
  `ProcessInfo`'s metadata and its deinitializers stay in `statistics`, while its code is dropped.
- **`print` of an integer needs `memmove`.** Embedded Swift 6.4.3 moves the digits to the front of
  their buffer (`_toStringImpl`), which the toolchain does not supply. `print` of a literal links
  without it, so a program can work until it prints its first number.
- **Every allocated input section needs a rule in `kernel.ld`.** The linker puts an unplaced one
  where its own heuristics choose, which can be before `.text`, moving the entry point. The script
  asserts that `_start` is the first byte.
- **The kernel is linked at `0x4020_0000`, 2 MiB above the start of RAM.** QEMU writes a 1 MiB
  device tree at the start of RAM and silently leaves it out when the kernel starts lower. The
  platform's `memory-map.ld` asserts the distance.
- **A build step reruns on a changed command or input, not on a newer file.** `Tools/build-step.sh`
  records what each step was built from; see [build products](ARCHITECTURE.md#build-products).
  `make -B` forces every step.
- **`BUILD_DIR` comes only from the make command line,** or from `MAKEFLAGS`, which make reads as
  the command line; never from the environment, because `make clean` deletes it. The self-test
  builds set it to `build/selftest-*`. `clean` checks it whichever way it came, and the check is
  `override`, so the command line cannot replace it.
- **The EFI kernels do not compile `Tests/Guest/Boot` or build a guest domain.** Their `Core`
  comes from `Kernel/Core` and the interactive sources in `System/`. Its domain
  search paths include only drivers and services. Keep calls to guest scenarios
  in `System/Profiles/Direct.swift` or `Tests/Guest/Boot/`. An EFI call into one
  of these files fails to compile even when a direct build has left guest modules behind.
  `make test-efi-inputs` reads what their `Core` was compiled from.
- **An expected boot line lives in `mk/boot-lines.mk`, its test in the Makefile.** The root holds
  each boot test's target and recipe, and the recipe names the lines the included file defines.
  Change a line there, and its Swift constant with it: `make lint` compares the two.
- **`.gitignore` anchors `/build/` to the root.** Git matches names without regard to case on
  macOS, and an unanchored `build/` hides the sources in `Tests/Build`.

## Swift under the kernel's flags

- **Unsafe code must be marked.** `-strict-memory-safety` is an error. An unsafe operation needs
  the `unsafe` keyword and a comment saying what makes it valid, and `make lint` refuses the word
  in code outside the files `UNSAFE_FILES` in `Tests/Lint/source-checks.sh` lists. In `Arch`,
  `IdentityTableMemory.swift` is the one file that turns a table's physical address into a
  pointer.
- **A struct that stores an unsafe pointer must say `@safe` or `@unsafe`** under
  `-strict-memory-safety` ("has storage involving unsafe types" otherwise). `@safe` says it keeps
  the pointer to itself, as `PageFrameAllocator` does.
- **`discard self` in a public `~Copyable` type needs `@frozen`.** `PageFrameRun` and
  `BootAuthority` both are. A run's `deinit` traps, so it must be given back (`free`) or given up
  (`relinquish`, internal to `Support`); the host tests return frames as plain ranges through the
  allocator's internal `free(frames:)`.
- **Optional chaining into a `~Copyable` stored property copies it.** `unsafe
  devices?.controller.enableShared(line)`, through the optional `devices` to a noncopyable
  `controller`, fails with "copy of noncopyable typed value" in 6.4.3. Give the outer type a
  `borrowing` method that makes the call, and chain to that: `unsafe devices?.enableShared(line)`.
- **Partly consuming a public `~Copyable` struct from another module needs `@frozen`.** Taking
  `device.window` and `device.line` apart in `Core` fails with "cannot partially consume non-frozen
  type"; `DomainDevice` is `@frozen` for this.
- **Reading one element of an `InlineArray` in a loop may copy the whole array each time.** At
  `-Osize` in 6.4.3 a 256-byte `InlineArray` parameter was copied with `memcpy` for every word read,
  which made SHA-256 over thirty times slower. Pass its `span` and index that; look for `memcpy`
  in the disassembly when a loop over a table is slow.
- **A getter cannot return a `Span` or a `MutableSpan`** without the experimental `Lifetimes`
  feature in 6.4.3 ("'@_lifetime' attribute is only valid when experimental feature Lifetimes is
  enabled"; "a mutating method cannot return a ~Escapable result"). Lend it to a closure instead,
  as `PageBuffer.withBytes` does: a closure's span needs no annotation, and the compiler refuses
  one returned out of it.
- **An escaping closure cannot consume a noncopyable value it captures** ("cannot be consumed when
  captured by an escaping closure"), so `Task { send(buffer) }` does not compile. Keep the values
  in a `final class` the task captures, as the filler's `Leftovers` does.
- **Taking a stored property out of a noncopyable struct of another module needs the struct
  `@frozen`** ("cannot partially consume 'used' of non-frozen type"). someOS hands values out by
  a method instead, as `UsedChain.take(_:)` does.
- **A call to a function that returns `Never` after a noncopyable local is declared warns "will
  never be executed"** on the local's declaration, as its destruction is unreachable. The entropy
  domain's deliberate fault returns `Void`, its body failing a check, so the warning does not
  arise.
- **`atomicMemoryFence(ordering: .sequentiallyConsistent)` compiles to `DMB ISH`** for this target,
  and `.acquiring` to `DMB ISHLD` (seen in the compiler's assembly): what the virtio rings use.
- **Comparing a noncopyable optional that `try?` gave with `nil` may leak its value.** In 6.4.3,
  `let more = try? await stream.read(…)` and then `more == nil` in a loop never let a page of a stream go:
  forty of them used up the domain's allowance, and nothing reported a fault. Bind the value in the
  condition, `while let page = try? await …`, which lets it go.
- **Swift's `Array` cannot hold a `~Copyable` element** in 6.4.3, and a tuple cannot either. Keep
  noncopyable values in named stored properties, or as plain values (a range) in the tests.
- **Swift Testing's macros cannot take a noncopyable value.** `#expect(heap.statistics == …)` or
  `#require(heap.allocate(…))` on a `~Copyable` heap does not compile ("requires that 'Heap'
  conform to 'Copyable'"). Read the value into a copyable local, or through a small helper, first.
  The same goes for a mutating call: `#expect(queue.signal() == nil)` does not compile ("cannot use
  mutating member on immutable value"); call it into a local, then check the local.

## Memory

- **Allocation is legal only in thread context after `KernelHeap.start`.** Classes, arrays,
  dictionaries and escaping closures allocate, and so does an option-set array literal such as
  `[.portEnabled, .transmitEnabled]` (combine options with `union`). Before the heap exists the
  hook panics with `allocation before the kernel heap exists`; in an interrupt, a fault or a panic
  with `allocation in exception context` (or `memory freed in exception context`). Early boot and
  the interrupt path therefore allocate nothing, and `make test-exception-paths` proves it for the
  interrupt and fault paths at build time. A lazily initialized global in a handler fails that
  check too: `swift_once` calls through a register.
- **The kernel stays below bit 63.** Embedded Swift 6.4.3 treats an object whose address has bit
  63 set as immortal: retain and release do nothing and copy-on-write breaks. That is why the
  kernel runs in the lower half at virtual = physical, and why any Swift program's heap must lie
  below bit 63.
- **No Swift runs with translation off.** `_start` turns on translation and both caches before
  `kernelMain`, so every `Atomic` operation works: exclusive pairs and atomic memory instructions
  are guaranteed on Normal, Write-Back, Shareable memory (Arm ARM B2.12.2), which all of the
  kernel's RAM is. Only `_start` and `arch_core_start`, a started core's own first steps, must hold
  none; `make test-boot-stub-exclusives` checks it.
- **No console before `Machine.prepareEarlyConsole()`.** `boot.S` maps only the kernel's own
  memory. The first statement of `kernelMain` maps the early console's page; a panic before it
  faults again inside the fault path and ends as a hang.
- **Nothing is mapped that nobody claimed.** A device's registers are mapped when its driver
  takes them (`Device.takeRegisters(_:mappingInto:)`); a stray access to any other address,
  `0x0` included, panics with `read of unmapped memory` or `write to unmapped memory`.
- **Unaligned accesses are allowed to RAM, not to registers.** `SCTLR_EL1.A` is 0 and the
  kernel's RAM is Normal memory, so the compiler may emit unaligned loads and `-mstrict-align` is
  gone. Device memory still faults on one; `Register` refuses an unaligned register.

## Threads and tasks

- **Threads are cooperative.** A thread keeps the CPU until it calls `Scheduler.yield()`,
  `sleep(ticks:)` or `exit()`, waits on an `Event` or joins a thread; a loop that waits without
  any of those starves every other thread, though interrupts still arrive. When nobody is ready
  a core runs its idle thread, which gives the kernel lock up and waits in `wfi`. `Scheduler` panics in exception
  context, and no Swift code outside it switches threads (`make lint`). A thread ends by returning
  from its body: `Scheduler.exit()` is private, since a call from inside a body would skip the
  body's releases and `defer`s (`Tests/Build/Rejected/Core/`). Do not hold a reference to a thread
  across a switch in new scheduler code: on a thread that finishes, it stays on the dead stack for
  ever, so the object leaks.
- **A loop of `yield()` keeps the kernel lock.** With nobody ready, `yield()` returns at once and
  never gives the lock up. When another core already runs the box the loop waits for, that box cannot
  enter the kernel for its next call, and both wait for ever. Wait with `sleep(ticks:)`, `join()` or an
  `Event`. The pipes' demonstration once hung so.
- **A thread may wake on another core.** After a sleep, a wait or a yield the thread goes on on
  whichever core took it: read `Machine.coreIndex` again after anything that may switch. A value
  read before is the core it slept on (the cores' demonstration once checked the wrong core so).
- **Own code can move between two instructions.** Even an atomic load of the exception bits
  can describe the wrong core by the time the job reads its core number. A stronger ordering
  cannot pin the job. `ExceptionContext.isActive` relies on IRQs staying masked throughout
  each handler. Revisit this before allowing a handler to unmask IRQs.
- **Kernel code that waits must give the kernel lock up.** A loop that waits for another core with
  the lock held waits for ever, or until a tick: the other core needs the lock to do anything.
  Wait as the idle thread does (`KernelLock.waitForInterrupt`). Whatever a loop waits for while
  the lock is lent, it must touch nothing of the kernel's.
- **A CPU register outlives the thread that set it.** `TTBR0_EL1`, `FPCR`, `FPSR` and `TPIDR_EL0`
  belong to the core, not the thread: a value a thread leaves there stays on that core when the
  thread moves to another. A box's tree left in `TTBR0` after the box's thread moved, then freed on
  the other core, made the first core fault on its own code; `Machine.runBox` now switches back
  after each run.
- **Cache maintenance "for all" may mean one core.** `IC IALLU` and the set/way instructions act
  on the core that runs them; `IC IALLUIS`, `TLBI …IS` and maintenance by address reach every core
  (Arm DDI 0487 M.d, D7.5.9.12). QEMU's TCG models no caches, so the wrong one passes every test
  here: check the suffix when code written on one core may run on another.
- **A spinning core slows the one it waits for, under TCG.** With `-accel tcg,thread=single` QEMU
  runs every core on one host thread in turn, so a core spinning for a lock spends emulated time the
  holder needs; the stack-starvation test passed its ten seconds without the `YIELD` in every lock
  wait (`Machine.pauseWhileSpinning`).
- **Each core's timer has its own phase.** With four cores, a tick on CPU 2 can arrive just
  before CPU 1's next tick. A probe that starts on either tick can miss the deadline on CPU 1
  repeatedly even when CPU 1 receives the signal. `CoresDemonstration.waitForIdleCores` waits
  for the timer on the peer that will receive the signal. Keep `IdleWakeProbe` in sync with
  the order in which `Scheduler.wakeIdleCores` selects peers.
- **An idle core is not always asleep.** A core whose tick woke it while another held the kernel
  lock spins for the lock, still running its idle thread; given the lock, it takes a ready thread
  without any signal. The wake test waits for every other core to set its idle mark
  (`InterruptPath.isWaitingForInterrupt`), since any one of them can take the thread. It reads
  tick counts before checking the marks again, so a tick in between cannot pass for a wake signal.
- **A wait for other cores must pause too.** Under `thread=single` QEMU moves to the next core when
  the running one pauses or waits, or after a long slice of its own: a panic that waited a hundredth
  of a second without `YIELD` found a core of four not stopped three times in four.
- **Tasks run on one kernel thread, and must not block or switch it.** `KernelExecutor` runs every
  job on its thread, sixteen at a time, then yields. In a task's code `Scheduler.yield`, `sleep`
  (zero ticks too), `Event.wait` and `join` panic ("a task cannot block or switch its thread"): a
  task waits and gives way with `await`, and sleeps with `KernelClock`. A task that computes for
  long without an `await` holds every other task and thread back, as a thread that never yields
  does.

## Tests

- **A screenshot after the display ends shows QEMU's placeholder, not the frame.** The display's
  end resets its GPU, and QEMU's reset takes the scanout off the screen (observed with
  `-no-shutdown`: a black screen with a line of text). So the kernel holds the compositor, and
  with it the display's last life, for a second after the compositor's line
  (`DisplayDemonstration.screenHold`), and `make test-display` takes the screenshot in that second;
  it took it 0.01 s after the line. In QEMU's window that second is a flash, so `make run-display`
  boots a kernel built to hold for thirty. The display's first life ends the same way, halfway
  through the frames: the screen may show the placeholder until the next life sets the scanout.
- **QEMU's window on a Retina display shows a quarter of the screen until it is resized.** The
  cocoa display opens a window of 320x240 points for the 640x480 screen and draws the screen's
  lower left quarter in it at twice its size (QEMU 11.1.4, observed 2026-12-14 with
  `screencapture`). With `zoom-to-fit=on`, resizing the window once makes it show the whole screen
  scaled to the window; without it, the window has no such scaling. `make run-display` turns it on
  and holds the screen thirty seconds, time to drag a corner. The desktop launcher
  also [sizes its own QEMU window](architecture/Graphics.md#desktop) when macOS allows it.
- **The display test replaces `-monitor none`.** `QEMU_MACHINE_FLAGS` turns the monitor off;
  `with-monitor` swaps that for a Unix socket, so a change to the flags' monitor spelling breaks
  the swap, and the capture then finds no socket.
- **An expected line may not hold an apostrophe.** The Makefile passes each one to the boot test
  in single quotes (`--expect-line-start '$(…_LINE)'`), so "disk's" ends the quote and the shell
  fails on the rest. Say "the end of the disk".
- **The disk image cannot show a flush.** QEMU writes the image's file through the host's cache and
  flushes it when it exits, so the image holds the scribe's bytes whether or not the disk domain
  flushed. The flush shows only in the queue trace, as a chain of one read and one written
  descriptor (`Tests/Boot/check-virtio.sh`).
- **Comparing two strings does not link.** `==` on `String` compares Unicode, and the linker then
  misses `_swift_stdlib_getNormData`, its neighbours and `memcmp`. A type
  with a string in it gets that `==` by being `Equatable`. Compare `utf8` with `elementsEqual`, as
  `Tests/Guest/Domains/Author/Passage.swift` does. A string as a dictionary's key needs the tables too.
- **A dropped sender is seen at once, but not acted on at once.** A domain that drops one capability
  and then sends on another finds that the far side may serve the second first: the two wake two
  tasks, and their turns on an actor can fall either way. Ask the channel, `Receiver.isAbandoned`,
  rather than trust the order (`StorageService.claimSession(for:isWriting:)`).
- **`CheckedContinuation` is not in the embedded concurrency module,** and a domain may not write the
  unsafe one. A domain's task waits for another by a channel (`Domains/Services/Storage/Turnstile.swift`).
- **A comparison of what the kernel holds counts the test's own values.** `KernelHoldings.now` taken
  while an array of the result is still alive finds its bytes in the kernel heap, and reports a leak
  that is not there (observed 2026-12-21: two `DomainEnd` values, 128 bytes more). Look at the result
  in a function of its own and keep only a `Bool`, as `ShellCheck.stopsEachStageOnOneStack()` does.
- **The kernel heap's use depends on where its objects are, not only on which.** `BlockHeap` gives a
  block whole when what is left of it is shorter than `minimumBlockBytes`, and counts that tail as used.
  The same live objects can count up to 31 bytes more after a launch moved one of them (observed
  2026-12-21: 16 bytes in one round, gone in the next). A comparison after warm-up uses
  `KernelHoldings.holdsTheSame(as:)`, which allows less than one block, so anything left behind still shows.
- **The boot's lines are written twice: in the kernel's Swift and in what the tests expect.** The
  pass marker and the panic prefix (`Tests/Boot/boot-test.sh`), the deliberate panic's reason, the
  banner, memory, translation, timer and tick lines and the second owner's reason (`mk/boot-lines.mk`),
  and the fault reasons, the half line and the deliberate faults' addresses
  (`Tests/Boot/check-fault.sh`). Change both sides together: `make lint` runs
  `Tests/Lint/boot-strings.sh`, which names a pair that disagrees. The timer line also holds the
  timer's interrupt ID, 27, from QEMU's device tree. `check-fault.sh` also holds each fault's
  observed syndrome and compares both diagnoses with QEMU and the ELF; the upper-half read starts
  with an unusable SP.
- **`make test-fixture` compiles a rejected source only as far as SIL** (`-emit-sil`), against
  the kernel's modules, which it builds first. Ownership errors such as "consumed more than once"
  are found there and not by `-typecheck`. The fixtures under `Rejected/Drivers/` compile inside
  the Drivers module to exercise its file-level access controls.
