# Interrupts, cores and Swift concurrency

[Architecture](../ARCHITECTURE.md) · [Invariants](../INVARIANTS.md) · [Testing](../TESTING.md)

An interrupt records an event. A scheduler decision runs a thread, and an executor
on a thread can resume a Swift job. These steps happen in different contexts.
Only the latter two can allocate or manipulate queues of suspended tasks.

1. [Interrupts and the tick](#interrupts-and-the-tick) — from the GIC to the timer handler.
2. [Cores](#cores) — startup, kernel lock and interprocessor signals.
3. [Threads](#threads) — stack ownership, context switching and blocking.
4. [Tasks](#tasks) — Swift jobs, continuations and cancellation.

Start with [InterruptPath](../../Kernel/Core/Interrupts/InterruptPath.swift),
[Scheduler](../../Kernel/Core/Threads/Scheduler.swift) and
[KernelExecutor](../../Kernel/Core/Concurrency/KernelExecutor.swift).

## Interrupts and the tick

1. **The controller.** `GICv2` (`Kernel/Drivers/Interrupts/GICv2.swift`) claims the node
   compatible with "arm,cortex-a15-gic", takes its two windows (the distributor and the CPU
   interface), unmasks every priority and turns on Group 0 at both. On `gic-version=3` there is
   no such node and the boot panics: `make test-other-controller`. It enables no interrupt
   itself and leaves the enable and group bits as reset left them (IHI 0048B.b Table 4-1, 4.3.4);
   QEMU resets them disabled and into Group 0.
2. **The line.** The timer node's third `interrupts` entry is `<1 11 0x304>` on two cores: a private
   peripheral interrupt, number 11, so ID 16 + 11 = 27. `Device.takeInterrupt` turns the
   binding's cells into an `InterruptID`, and the third cell's low bits into the line's trigger (1
   a rising edge, 4 an active-high level); anything but a private or shared interrupt in range,
   with one of those two triggers, is refused with a typed error. `enable` refuses a shared
   interrupt the same way: a shared line is routed for a driver domain instead (see [Driver domains](Drivers.md#driver-domains)).
3. **The timer.** `Timer` (`Kernel/Arch/aarch64/Timer/`) is the EL1 virtual timer: it reads the
   counter's frequency (62.5 MHz in QEMU), sets the compare value one tick ahead and enables the
   timer, with an `isb` after each write. Every core has its own (Arm ARM D12.1.1) behind the same
   registers, so `Timer` keeps only the tick's length and acts on the calling core's. The interrupt is level-sensitive: it stays asserted
   while the count is past the compare value.
4. **Unmasking.** `InterruptPath.start` stores the controller, the timer, the line and a tick
   counter per core in the one variable exempted with `nonisolated(unsafe)`, then unmasks
   interrupts. It is written once, before any other core starts, and only read after: each core's
   handler borrows it and acts on its own core's banked registers (IHI 0048B.b, 4.1.4) and its own
   atomic counter. A started core turns on its half with `InterruptPath.startThisCore`: its CPU
   interface, its timer and the timer's line in its bank of the distributor.
5. **The entry,** `interrupt_entry` in `Vectors.S`, makes an 800-byte frame on the interrupted
   stack, saves `x0`–`x30`, `ELR_EL1`, `SPSR_EL1`, `FPCR`, `FPSR` and `q0`–`q31` (one macro
   lists them for both save and restore), calls `kernelInterrupt`, restores everything and
   returns with `eret`.
6. **The handler,** `InterruptPath.handle`: reads `GICC_IAR` (a spurious ID ends here), checks
   the interrupt ID and dispatches it. For the timer it moves the core's compare value forward by one tick from its previous
   deadline, read back from `CNTV_CVAL_EL0` (so the tick does not drift, and the line drops before
   the interrupt ends), adds one to its core's tick counter, and writes the same value to
   `GICC_EOIR`. The boot core's count is the kernel's time. A line adopted for a driver domain is
   disabled, recorded in the pending set and completed. A wake signal is completed
   immediately. A stop signal records the core as stopped and halts it. Any other interrupt
   panics. `AcknowledgedInterrupt` is `~Copyable` and `complete` consumes it, so ending
   one interrupt twice does not compile.

## Cores

1. **Which cores.** `DeviceTree.cores` yields the `reg` of each enabled child of `/cpus` whose
   `device_type` is "cpu" and whose `enable-method` is "psci": its affinity, 0 and 1 on QEMU with
   `-smp 2`. A core is numbered by `MPIDR_EL1.Aff0` (`Machine.coreIndex`), below eight, the most
   a GICv2 serves (IHI 0048B.b, 2.1); `PerCore<T>` is an `InlineArray` with one element per
   number. `verifyStartState` refuses a boot core the kernel cannot number.
2. **Its first thread.** `CoreStartup.run`, on the boot core, makes a thread for each other core
   (`Scheduler.makeCoreThread`), on a thread stack, with the core's Swift entry, and keeps it for
   good. It becomes the idle thread of that core alone.
3. **The firmware call.** `Machine.startCore` issues `DSB ISH`, so every write of the boot core's
   is visible, and makes the PSCI call `CPU_ON` (`0xC400_0003`) with the core's affinity, the
   physical address of `arch_core_start` and the thread's context word as the context ID (PSCI
   DEN0022F.b, 5.6); a refusal is a `CoreStartError`.
4. **`arch_core_start`** (`Boot/boot.S`) is entered with translation and caches off and
   interrupts masked, the context ID in `x0` (6.4.3). It runs `_start`'s own steps, shared as
   macros: floating point, `SP_EL1`, the vectors, the granule check, then the kernel's tables
   (`__boot_tables_start`, ASID 0), `TCR`, `MAIR` and `SCTLR` with translation and both caches
   on. It reads the thread context only after that, once its caches are on. Then it enters
   the thread through `arch_enter_context`, the second half of a switch.
5. **The core's Swift.** `CoreStartup.runStartedCore` turns on its half of the interrupt path (its
   CPU interface, its timer, the timer's line and the two signals below), takes the kernel lock
   and joins the scheduler (`Scheduler.joinThisCore`): its first thread becomes its idle thread.
   The boot core waits, without the lock, until each started core has counted three ticks, at
   most a second, then prints `someOS: cpus: 2 started, each ticking on its own timer`.
6. **The kernel lock** (`Threads/KernelLock.swift`). Every discipline the kernel keeps by hand
   says that thread context never overlaps itself; with several cores that holds because kernel
   code runs only under one lock, a `SpinLock` (`Support`) with the number of the core that holds
   it. The boot core takes it as `kernelMain` starts. A thread gives it up only where it stops
   running kernel code: as it enters a typed domain's own code (`OwnCode.giveKernelLockUp`), as
   it runs a box at EL0 (`HardwareDomain.runWithoutKernelLock`), and while its core waits for an
   interrupt (`KernelLock.waitForInterrupt`); it takes it back before it runs kernel code again: a
   kernel entry from own code (`TypedDomain.asKernel`), a preemption (`OwnCode.yieldPreempted`),
   the end of own code, a box's exit to EL1 for a call, a fault or an interrupt. A switch hands it over: the thread switched to
   goes on holding it on the same core. The lock is taken only once the depth is raised, so a
   tick never preempts a thread that waits for it. `Scheduler` and `KernelHeap` check it
   (`KernelLock.requireHeld`); a second take by one core is a panic, not a hang.
7. **One ready queue, an idle thread per core.** [RunQueue](../../Kernel/Support/Threads/RunQueue.swift)
   keeps a single list of ready threads. Whichever core asks next takes the thread at
   the front. Running and idle threads are tracked separately for each core. An idle
   core masks interrupts, releases the lock and waits in `wfi`. A pending interrupt
   ends `wfi` even while masked, so a signal sent just after the lock is released
   still wakes the core (Arm DDI 0487 M.d, D1.7.2.1).
8. **Signals between cores** (`GICv2+Signals.swift`, `CoreSignal`). A software-generated
   interrupt, written to `GICD_SGIR` with a target list (IHI 0048B.b, 4.3.15); each core learns
   its own target bit from `GICD_ITARGETSR0` (4.3.12). Signal 0 wakes an idle core: the scheduler
   sends it, after a thread is made ready, to as many idle cores as there are ready threads, so a
   woken thread runs at once and not at that core's next tick. Signal 1 stops a core for a panic.
9. **A panic stops the others first.** The first core to panic wins an atomic flag and sends
   signal 1 to every core that joined; each halts in its handler and sets its bit in a mask. The
   panicking core waits up to a tick for every bit, then prints alone; a core that did not stop
   in time is named by a line before the panic's (`someOS: a core did not stop before the
   panic`), which every panic test rejects. A core that panics second halts in silence. A core
   waiting for a lock with interrupts masked checks the flag each time round
   (`pauseOrHaltForPanic`), and pauses with `YIELD` otherwise: under QEMU's single-threaded TCG a
   spinning core takes half the emulated time from the core it waits for.
10. **What a domain's own code shares.** Own code runs on any core, without the lock. Its arena,
    which kernel code on another core may free into, has a lock of its own. Kernel callers
    already hold the kernel lock. Own code takes only the arena lock (`OwnCode.withArena`),
    on the kernel stack at a raised depth. Interrupts remain enabled, but a tick cannot preempt
    the holder. Neither path takes the kernel lock while holding the arena lock.
    Why a job was abandoned is recorded through the thread's fifth word, which points at a
    variable of the `OwnCode.run` that runs it, so two cores abandoning at once write two places.
11. **A box leaves its tree behind.** After each run of a box, `Machine.runBox` switches `TTBR0`
    back to the kernel's tree: the box's thread may next run on another core, and its box end
    there, while a core that kept the box's tree would walk tables given back. A box's code is
    written on one core and may run on another, so the kernel makes it fetchable with
    `IC IALLUIS`, which reaches every core, where `IC IALLU` reaches only its own (Arm DDI 0487
    M.d, D7.5.9.12); `DC CVAU` by address already reaches them all. A box runs without the kernel
    lock, so boxes run on several cores at once; between the release and EL0, and between EL0
    and the take, its thread touches only its own tree and registers.
12. **Concurrent execution checks.** Every boot test runs on `-smp 2` with `-accel tcg,thread=single`, so QEMU logs
    one exception's lines together, and `test-boot-smp4` runs the whole boot on four;
    `test-core-fault` faults on the second core, and requires that the first stopped before the
    panic printed. Each core records the domain it runs after releasing the kernel lock and clears
    the record before waiting to reacquire it. A tick samples the records of two cores
    (`InterruptPath.domainsSeenAtOnce`). The records cover the call into a domain, including
    the transition between EL1 and EL0 for a box. The boot test independently checks that
    QEMU entered EL0 twice before either box exited. Only the twins run together.
    For the wake test, the boot thread lends the lock until all other cores are waiting
    and the lowest-numbered one has ticked. With one runnable thread, this is the peer
    that `Scheduler.wakeIdleCores` signals. [IdleWakeProbe](../../Kernel/Support/Cores/IdleWakeProbe.swift)
    selects it from the wait mask. Under the lock the boot thread reads that peer's tick
    count, checks all wait marks again, then makes a thread ready. It lends the lock while
    keeping its own core busy. The thread must run on the selected peer before its next tick.

## Threads

A thread is a `KernelThread` (`Kernel/Core/Threads`): a name, a body, a stack and a context. The
kernel is not preemptible, so a thread leaves the CPU only when it yields, sleeps, waits, joins or
returns from its body; an interrupt borrows the CPU and returns it to the thread it interrupted, touching no
thread on the way. The one exception is a typed domain's own code, which a tick preempts (see [Typed domains](Domains.md#typed-domains)): its thread then yields as kernel code, so every discipline the kernel keeps by hand still
holds.

- **The stacks.** The last gigabyte of the kernel's 512 GiB, `MemoryMap.threadStacks`, is cut into
  32 KiB slots (`ThreadStackLayout`, `Support`): a 16 KiB guard that is never mapped, then a 16 KiB
  stack. `ThreadStackRegion` tracks the slots in a 4 KiB bitmap held inline, so the bookkeeping
  never allocates; slots go out lowest first. The first time a slot is used, `KernelMemory` maps
  four new page frames there; a slot given back keeps them, and the next thread gets it as it is.
  Nothing is ever unmapped, so there is still no TLB maintenance. An overflow faults in the guard,
  and `Fault` reports `overflow of a thread's stack` with the slot.
- **The switch.** A resting thread is a context word, one 64-bit word holding its stack pointer;
  below it lies the switch frame. `arch_switch_context` (`Kernel/Arch/aarch64/Threads/context.S`)
  pushes what a function call must preserve under AAPCS64, `x19`–`x30` and `d8`–`d15`, stores
  `sp` in the running thread's word, loads the other thread's, pops its frame and returns into it.
  The frame also keeps `TPIDR_EL1`, the thread's pointer. Nothing else needs saving, because a
  thread leaves the CPU only by calling the switch. A new thread's word sits below its block at
  the top of its stack, over a frame `arch_make_context` writes, whose `x30` is `arch_thread_start`
  and whose `x19` is the entry; the boot thread's word is in `.bss`.
- **Thread-local storage.** Each thread has a block: a 16-byte control block, then the image's
  `.tbss`, zeroed (`kernel.ld` sizes it as `__thread_block_size`; `.tdata` must stay empty).
  `TPIDR_EL1` points at it, so a thread-local variable is one local-exec access from it. A new
  thread's block is the top of its stack, which `arch_make_context` zeroes; the boot thread's is
  `__boot_thread_block` in `.bss`. Two users today: the concurrency runtime's per-thread state
  (see [Tasks](Scheduling.md#tasks)) and the kernel's four thread words (`Threads/abandon.S`): the resume point, the
  kernel depth, the heap the running code allocates from, and the holder whose code runs.
- **The scheduler.** `RunQueue` (`Support`) decides: a thread that gives way joins the end of the
  ready queue and the front one runs; a finished thread goes to a list. `Scheduler` (`Core`)
  applies the decision: it reads both contexts, lets go of the threads, then switches, so no
  reference survives on a finished thread's stack. A thread cannot give back the stack it runs on,
  so whichever thread runs next takes the finished threads' stacks back to `KernelHeap`. The run
  queue is the kernel's third hand-exempted variable: thread context only, under the kernel lock,
  both of which each entry point checks, and never across a switch.
- **Sleeping and the idle thread.** `Scheduler.sleep(ticks:)` files the thread under the tick it is
  due, in a list sorted by tick. The interrupt handler only counts ticks; before every switch the
  scheduler reads the count and moves the due sleepers to the end of the ready queue. When nobody
  is ready a core runs its idle thread, never in the queue: it gives way if anyone is ready, and
  otherwise gives the kernel lock up and waits in `wfi` for the next interrupt, with interrupts
  masked from before the release, so a tick or a signal that lands after its look still ends the
  wait (Cores, item 7).
- **Events and joining.** An `Event` keeps its waiters and one remembered signal in a `WaitQueue`
  (`Support`): a wait with a signal pending takes it and goes on; otherwise the thread blocks
  until a `signal()` makes it ready, first come first served. `wakeAll()` makes all current waiters
  ready without saving another signal. `join()` adds the running thread to
  the target's joiners and blocks; when a thread's body returns, the scheduler makes the joiners
  ready before the thread leaves. That exit is private to `Scheduler`: called from inside a body it
  would never return to the body's frames, whose releases and `defer`s would not run. The body
  itself is let go before it runs, so what it captured goes when it returns, even while someone
  keeps the thread's handle.
- **The switch keeps the callee-saved registers.** The boot checks it: `arch_check_callee_saved`
  (`register-check.S`) fills x19–x28 and d8–d15 with values that depend on the stack, two threads
  yield to each other through it, and each must get its own values back.
- **Handlers stay out.** `make test-exception-paths` refuses any path from the vector table to
  `arch_switch_context` or to any function of `Scheduler`, `Event`, `KernelThread`, `RunQueue` or
  `WaitQueue`, found by demangled name.
- **A switch has two steps.** `RunQueue.depart(_:)` records what becomes of the running thread,
  then the scheduler wakes due threads and tasks, then `takeNext()` chooses. A thread departing
  to wait can be made ready in between, and then it goes on: the executor's thread, about to wait
  for jobs, is woken by the task its own switch resumed.

## Tasks

Swift's `async` functions, tasks and actors run on the kernel's own executor
(`Kernel/Core/Concurrency`). The toolchain ships no concurrency runtime for
`aarch64-none-none-elf`, so the build makes one: `Tools/build-concurrency.sh` compiles the
`_Concurrency` module and the runtime's C++ half from the pinned Swift 6.4.3 source archive with
the toolchain's own compilers, as the stdlib's CMake does for its other embedded targets; `Core`
imports the module and the kernel links the archive.

- **The runtime's state is per thread.** Built with no threads, the runtime keeps the running task,
  the executor tracking and the task-local fallback in three variables it marks
  `SWIFT_THREAD_LOCAL`, which it defines as nothing. The script builds against a copy of the
  runtime's `Threading` headers that defines it as `thread_local`, and compiles with `-mtp=el1`, so
  the three are in `.tbss` and each kernel thread has its own: a domain's thread that switches in
  the middle of a job, and a thread abandoned in the middle of one, leave no task behind on another.

- **The executor.** The runtime hands every job without an executor of its own, a new task, a task
  resumed, an actor's turn, to `swift_task_enqueueGlobalImpl`, which `KernelExecutor.swift`
  defines with `@_silgen_name`, so with the Swift calling convention `ExecutorImpl.h` declares.
  It appends the job and signals an `Event`. The executor's kernel thread runs up to sixteen jobs,
  oldest first, each on `KernelExecutor.shared`, then yields; with no job it waits on the event. So
  the scheduler is the executor's idle state, and threads and tasks share the CPU.
- **Sleeping.** `KernelClock.sleep(ticks:)` files the task's continuation in a `TaskSleepers`
  list (`Support`) under its due tick; `sleep(for:)` files it in a second list under a deadline on
  the system counter, `Machine.readCounter()` plus the duration in counts (`CounterSpan`, rounded
  up, saturating). A duration is never turned into ticks: the tick under way is partly over, and
  after a stall the timer delivers ticks close together. Before every switch the scheduler calls
  `KernelClock.wakeDue(atTick:)`, which takes the due continuations off both lists, reading the
  counter only when the second is not empty, and resumes them, which enqueues their jobs. A
  cancellation handler takes the entry off instead and resumes it with `CancellationError`;
  whoever takes it off resumes it, once. A deadline too far to count never comes; only
  cancellation ends that sleep. `Task.sleep(for:)` is the kernel's extension over the clock, since
  Swift's own is unavailable in Embedded Swift. A typed domain waits on a clock it was granted
  instead (see [Clocks](Domains.md#communication)): beside `KernelClock.wakeDue`, the scheduler
  calls `DomainClock.wakeDue()`, which reads only the clocks that have waits.
- **A task never blocks or switches its thread.** `Scheduler.yield`, `sleep`, `Event.wait` and
  `join` panic while the executor runs a job, before they change anything: blocking the thread
  would stop every task, the one that would wake it included, and switching away mid-job would
  leave the job's flag up while other threads run.
- **What the runtime calls.** `malloc` over the kernel heap, `abort` and `__cxa_pure_virtual` as
  panics, `memset_s`, `strlen` and `strncpy`; its diagnostics (`puts`, `vprintf`, `vsnprintf`)
  come only before an abort, and panic. They are in `RuntimeSupport.swift`.
- **Handlers stay out.** `make test-exception-paths` refuses any path from the vector table to the
  executor, the clocks, `TaskSleepers`, or the runtime's `swift_task…`, `swift_job…`,
  `swift_continuation…` and `swift_asyncLet…`.

## Current constraints

| Design choice | When to revisit it |
| --- | --- |
| Threads are cooperative: round robin with no priorities; a thread that never yields keeps the CPU. | A kernel thread that must run on time. |
| The scheduler checks sleepers at a switch or when an interrupt wakes an idle thread. The sorted sleep list orders deadlines. The tick interval gives no upper bound on [time to resume](../TESTING.md#task-wake-latency). | Timekeeping finer than a tick, or many sleepers. |
| An event remembers at most one signal. A broadcast wakes only current waiters. | A semaphore's count. |
| One kernel executor thread serves global jobs. A long job can delay other kernel tasks. Domain jobs run on their own domain threads. | A task that must run on time, or tasks on several CPUs. |
| A task's deadline is looked at only at switches; no one-shot timer for the nearest one. | A task that must wake on time to less than a tick. |
| Filing a sleep or taking one back searches a sorted array, in a time that grows with the tasks that wait on the same list. | Many domains on one clock, or many sleeping tasks in one: a heap. |
| The concurrency runtime's diagnostics panic with a fixed reason; its own message is lost. | Debugging the runtime itself. |
| A thread stack is 16 KiB, fixed, and its slot's frames are never given back to the frame allocator. | Many short-lived threads, or one that needs a deep stack. |
| The boot thread's stack is the boot stack, and it has no slot. | Never, unless the boot thread ends. |
| No interrupt stack and no nesting; every register, SIMD included, is saved on every interrupt, 800 bytes on the interrupted thread's 16 KiB stack. | Smaller thread stacks; measured interrupt latency. |
| The handler recognizes the timer, two software signals and the adopted lines, one bit each for shared interrupts 0 to 63. | A device numbered past 63. |
| GICv2 only, one priority; a shared line goes to the boot core alone, so its interrupt waits for that core, and is delivered at the next switch on any core. | Interrupt latency that matters, a GICv3 board. |
| The tick rate is a plain number; the deadline is not re-synchronized after a long stall. | Timekeeping finer than a tick, or a wall clock. |

## Verification

`make test-boot-smp4` exercises four cores. `make test-core-fault` checks
cross-core shutdown. `make test-task-switch` and `make test-thread-overflow`
exercise execution-context restrictions and stack guards. `make test-exception-paths`
checks compiled handler call paths. See [Testing](../TESTING.md) for the expected outcomes.
