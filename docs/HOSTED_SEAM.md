# The hosted seam: what `Core` asks of the machine

Invariant 15 says that everything above `Arch` and the drivers builds unchanged for the hosted
application. `make test-hosted-seam` checks the build half of that on every `make test`. It builds
everything above `Arch` for macOS, as Embedded Swift with the kernel's flags, against
`Kernel/Arch/host-stub`. The stub declares the public interface of `Kernel/Arch/aarch64` that the
modules above use, and runs nothing.

This report is the other half. A build checks names and types, not meaning. Below, each name of
the interface is sorted by whether its meaning carries to a Mac. It was written on 2026-12-14, when
the check first passed. It records what was there then; the check keeps the build half true from
then on.

## What the first build found

- **Everything above `Arch` builds for macOS unchanged.** That covers `Support`, `Platform`,
  `Drivers`, `SwiftOS`, the eight domains and `Core`, with no error and no warning. Nothing above
  `Arch` imports its C header, uses an ARM-only construct, or has a host conditional.
- **The interface is 110 public declarations in 24 files** (`Kernel/Arch/host-stub`, 472 lines).
- **Three public names of `aarch64` are used by nothing above it:** `BoxRegisters.generalCount`,
  `BoxRegisters.programCounter` and `MappedBytes.withSpan`. The stub leaves them out. They could
  be `internal`.
- **`Drivers` builds for macOS too.** It is plain Swift over MMIO addresses, so it compiles, but on
  a Mac it would have nothing to drive. `Core` uses 20 of its public names (see "Drivers" below).

So the seam has not rotted in the build's sense. What has piled up is in the shapes: places where
`Core` speaks ARM's, the device tree's or the boxes' language through a portable interface.

## The interface, by meaning

### Portable: the meaning carries to a Mac

| Names | Used by | What it would be hosted |
| --- | --- | --- |
| `ThreadStack`, `ThreadContext`, `makeContext`, `adoptBootContext`, `switchContext` | `Scheduler`, `KernelThread` | A stack from the host's memory and a context switch: `ucontext`, or a host thread per kernel thread with a hand-off. |
| `calleeSavedRegistersSurvive` | `ThreadDemonstration` | The switch's own check; the hosted switch has its own. |
| `counterFrequency`, `readCounter` | `KernelClock`, `TaskSleepDemonstration` | `mach_absolute_time` and its timebase. |
| `interruptsAreMasked`, `maskInterrupts`, `unmaskInterrupts`, `waitForInterrupt` | `ExceptionContext`, `OwnCode`, `InterruptPath`, `KernelLock`, `CoreStartup`, `Panic` | Reading and changing the host thread's signal mask and waiting with `sigsuspend`. |
| `pauseWhileSpinning` | `KernelLock`, `DomainArena`, `CoresDemonstration` (through `pauseOrHaltForPanic`) | `sched_yield`, or nothing. |
| `powerOff`, `halt` | `KernelMain`, `Panic` | Leaving the process. |
| `coreIndex`, `Timer.startOnThisCore` (M5.5, 2026-12-14) | `InterruptPath`, `ExceptionContext` | The calling host thread's number among the kernel's, and a tick timer per host thread. |
| `kernelDepth`, `canAbandon`, `threadHeap`, `threadHolder`, `threadRecord`, `enterKernel`, `leaveKernel` | `OwnCode`, `TypedDomain`, `InterruptPath` | Thread-local words. |
| `runAbandonable`, `abandon`, `onKernelStack` | `OwnCode`, `TypedDomain` | A jump back to a saved point (`setjmp`/`longjmp`), with own code on a second stack. |
| `Fault` and its `isFromOwnCode`, `isRunTimeCheckFailure`, `isThreadStackOverflow`, `instructionAddress`, `accessAddress`, `reason`, `writeDetails` | `DomainFault`, `OwnCode`, `Panic` | What a `SIGSEGV`, `SIGBUS` or `SIGTRAP` and its `siginfo` say. |
| `KernelMemory` and its page frames (`takePages`, `returnPages`, `memory(of:)`, `pageCount`, `freePageCount`), its thread stacks (`makeThreadStack`, `returnThreadStack`, `threadStacksInUse`), `MemoryError` | `KernelHeap`, `Scheduler`, `TypedDomain` | One region the host maps, cut into the same frames. |
| `adoptMemory(_:ram:)`, `prepareEarlyConsole` | `KernelMain`, `EarlyConsole` | Mapping that region; nothing to prepare. |

### Machine-named: the meaning carries, the shape is ARM's or the device tree's

| Names | Used by | Finding | Fix |
| --- | --- | --- | --- |
| `kernelFault(_ vector:)` (Core's entry) and `Machine.fault(vector:)` | `KernelFault` | `Core`'s fault entry takes the number of an ARM vector and hands it back to `Arch` to decode. A host's signal handler has no vector. | `Arch`'s entry makes the `Fault` and calls `Core` with it. The vector index stays in `Arch`. |
| `Timer.deviceTreeName` (`"arm,armv8-timer"`), `Timer.deviceTreeInterruptIndex` | `BootTicks` | `Core` finds the tick's interrupt by the ARM timer's compatible string and its index in the tree. | `Arch` finds the tick's line in the tree (`Timer.interruptLine(in:)`), so `Core` names no device. |
| `deviceTreeBlob()`, `DeviceTreeBlob`, `adoptFirmware(describedBy:)`, `FirmwareError` | `KernelMain`, `BootTicks` | The boot reads the machine from a flattened device tree and adopts its PSCI firmware. A Mac has neither. | The host layer gives a device tree of its own that describes the hosted machine. The tree is the portable description, so `Core` stays as it is. |
| `verifyStartState()`, `StartStateError` | `KernelMain` | Its cases (EL1, MMU, caches, writable memory that executes) are ARM's start state. `Core` only prints the reason. | Keep the call. The host checks what it can, and the cases become `Arch`'s own detail behind `reason`. |
| `coreAffinity`, `coreIndex(ofAffinity:)`, `startCore(affinity:on:)`, `CoreStartError` (M5.5, 2026-12-14) | `CoreStartup`, `ExceptionContext` | `Core` reads the cores as the device tree's `reg` values (`MPIDR` affinities) and passes them back to `Arch` to start; the error's cases are PSCI's refusals. A host has threads, not affinities. | `Arch` yields the cores it can start as `CoreIndex` values and starts one by its index; `CoreStartError` keeps only "not started". |
| `writeTranslation(to:)` | `KernelMain` | The boot prints the MMU's mappings. | Rename to what it shows, the kernel's memory map. The host prints its region. |

### No hosted meaning: boxes

VISION says that the hosted system has no hardware domains. Their whole interface is code that
`Core` runs only on a machine:

| Names | Used by |
| --- | --- |
| `BoxAddressSpace`, `makeBoxAddressSpace`, `endBoxAddressSpace`, `boxIdentifiersInUse` | `HardwareDomain`, `KernelHeap`, `BoxTurnoverDemonstration` |
| `BoxRegisters` and its `subscript(general:)` (x0 to x30) | `HardwareDomain` |
| `BoxStop`, `runBox` | `HardwareDomain` |
| `BundledProgram` (16 programs) | `HardwareDomain`, `DomainDemonstration` |
| `SharedRegisters` and its `floatingPointControl`, `floatingPointStatus`, `threadWord` (`FPCR`, `FPSR`, `TPIDR_EL0`) | `SharedRegisterDemonstration` |
| `DeliberateFault`, `faultOnPurpose` | `KernelMain`, self-test kernels only |

- **Finding:** these live in `Core` (`HardwareDomain` and four demonstrations) behind an interface
  the host cannot give. The stub repeats `BundledProgram`'s 16 cases, a second copy of the
  bundle's list, which the check keeps in line only by name.
- **Fix:** the host's `makeBoxAddressSpace` throws an error that says boxes are unavailable, and
  the boot skips the box demonstrations when it does. `HardwareDomain` stays as it is: on a
  machine a box runs AArch64 programs, so its registers keep AArch64's shape.

## Drivers

`Core` uses 20 public names of `Drivers`:
- the early and the full console (`EarlyConsole.open`, `stealForPanic`, `Console`);
- the interrupt controller (`InterruptController = GICv2`, `enable`, `acknowledge`, `complete`,
  `InterruptLine`, `InterruptID`), and since M5.5 `prepareThisCore`, which turns on the calling
  core's CPU interface;
- the device inventory (`DeviceInventory`).

The shapes are portable: a console that writes bytes, and a controller that enables, acknowledges
and completes a line. Only the choice of `GICv2` is machine-named, and it sits in `Drivers`, below
the seam. The hosted application gives its own `Drivers` with these 20 names: a console on a
terminal, and a controller over the host's signals.

## Not checked

- **Regular Swift.** The check builds `Core` as Embedded Swift for macOS. Whether it builds as
  regular Swift, and whether Embedded code can share a process with the regular runtime, are
  still the open questions VISION lists.
- **Linking and running.** Nothing is linked or run. `Core` defines `malloc` and the runtime's
  hooks, which would stand in for the host's.
- **Meaning.** The build cannot see whether `Core` relies on a machine's meaning through a
  portable name, for example that an interrupt arrives between any two instructions. The tables
  above are that reading, made once.
