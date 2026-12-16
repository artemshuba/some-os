# someOS Vision

This document describes the target architecture. See [Architecture](ARCHITECTURE.md)
for the current implementation.

## Design goals

someOS uses Swift's type system to isolate native services within a shared address
space. Code outside that model runs in hardware-isolated domains with limited rights.
Both kinds of domain acquire access to resources through capabilities.

## Related work

Singularity explored language-based isolation in C#. Theseus, RedLeaf and Tock use
Rust. Other influences include capabilities in Mach and seL4, recovery through restart
in MINIX 3 and Erlang, and Darwin's use of one kernel across multiple products.

someOS combines Swift ownership without a garbage collector, a kernel executor for
Swift concurrency and a shared authority model for typed and hardware-isolated domains.
The design targets both standalone machines and a hosted macOS application.

## Principles

1. **Two kinds of isolation domain, one model of authority.**
   - A *typed domain* is a Swift module compiled with unsafe code forbidden. It shares the kernel's
     address space and privilege level; calling it costs about as much as a function call.
   - A *hardware domain* runs any code, unprivileged, behind its own page tables. Calling it costs a
     context switch.
   - Untrusted code always goes to a hardware domain, which also keeps speculative-execution leaks
     (Spectre) out of the shared address space.
2. **Capabilities are the only authority.** A right is a value that cannot be forged or copied
   (`~Copyable`); holding it is having the right, and passing it is granting it. There is no ambient
   authority and no global namespace: a program starts with the capabilities it was handed.
3. **Messages transfer ownership.** Domains exchange typed values whose ownership transfers
   (`consuming`); nothing mutable is shared (`Sendable`).
4. **Asynchronous throughout.** No blocking system interface. The kernel's scheduler is the executor
   for Swift concurrency, and the tree of running programs is a tree of structured tasks: a child
   does not outlive its parent, and cancellation and priority flow down.
5. **System interfaces are Swift.** Protocols, enums and typed messages, not call numbers, flag words
   and byte streams.
6. **Faults are contained and supervised.** A driver is a domain. When it fails, its supervisor
   restarts it and the system keeps running.
7. **Legacy lives in a box.** A POSIX personality is a Swift module holding a fixed set of
   capabilities (a directory, a console); inside it presents the familiar world of global paths and
   file descriptors to C and C++ programs running in hardware domains. Outside, those programs can
   reach only what the personality was given. It grows in three steps: a ported C library for
   programs rebuilt for someOS; POSIX processes (spawn, pipes, signals, terminal, threads, sockets;
   `posix_spawn` before `fork`); binary compatibility with Linux programs.
8. **One kernel, many products.** Borrowed from how Darwin serves iOS, watchOS and visionOS:
   - the kernel knows no devices: hardware is described by the device tree and drivers are matched
     to it at boot;
   - the kernel has no user interface: windows, input and the shell are ordinary domains;
   - dependencies point down: kernel, system services, media, application framework;
   - a product is a composition root: one Swift file that says which modules start and which
     capabilities each receives. A desktop, a small-screen single-app device and a headless server
     are three such files over one source tree.
9. **Execution environments.** The same services should run in two environments.
   - *On a machine:* the real kernel boots in QEMU or on hardware. The layer that talks to hardware
     is developed and tested here: boot, exceptions, page tables, hardware domains, real drivers.
   - *Hosted:* the system runs inside a macOS application. A host layer stands in for `Arch` and the
     drivers: memory comes from macOS, the timer and the cores are host threads, the console is a
     window, the disk is a file, the display is Metal, input is window events. Everything above the
     bottom layer is run and tested here day to day.
   - Everything above `Arch` and the drivers is the same source in both. The whole difference is the
     bottom layer: two implementations behind one interface.
   - The host layer is thin. It imitates hardware at the driver interface, not at the level of
     registers, and holds no logic of its own; the work is in the real layer, tested on a machine.
   - Code above the bottom layer cannot use macOS libraries, and the compiler enforces it: the same
     source must build for bare metal, where those libraries do not exist.
   - Graphics through Metal in the hosted application is a side benefit.
10. **Storage uses typed, immutable objects**. An object is named by the
    hash of its bytes, a change is a transaction that makes a new version and moves a root, and an
    old root is a snapshot. The hash is a name and never a right: access is a capability, as
    everywhere. Files and directories are a later view of the same objects, for the POSIX
    personality. The store is a supervised typed domain, and the kernel knows none of its formats.

## The layers

```
Products        composition roots: what starts, with which capabilities
Shell and apps  typed domains (Swift)        | hardware domains (C, C++, anything)
Personalities                                | POSIX: libc, processes, Linux ABI
System services storage, display, network — typed domains, supervised
Kernel core     memory, scheduler and executor, capabilities, domains, channels
----------------- one interface; the same source above it on every target -----------------
Bottom layer    machine: Arch (boot, exceptions, MMU, context switch), device tree, drivers
                hosted:  the macOS application, host Arch, host drivers (file, window, Metal)
```

## Constraints and open risks

- **No ecosystem.** Nothing existing runs natively; ported software runs only through the POSIX
  personality and gets none of the system's safety inside its box.
- **Driver scope.** Drivers target QEMU virtual devices. An open hardware platform may follow.
- **The compiler is trusted.** A typed domain is as safe as the Swift compiler's checking; a
  compiler bug is a hole. Swift's strict memory-safety mode is not a proven security boundary.
- **No stable binary interface.** Embedded Swift specializes generics at build time, so layers are
  built together from source, and the boundary between separately loaded domains uses concrete
  types. Loading typed domains at runtime requires a dedicated loader.
- **Killing a typed domain** without harming the rest needs a heap and resource accounting per
  domain. M5 builds it: each domain's objects, tasks and actors live in an arena of its own, which
  is freed whole when it ends (stage 1), and messages carry only data and capabilities (stage 2),
  so nothing outside points into it.
- **The hosted system has no hardware domains**, so ported C software runs only on a machine until
  those domains are mapped onto macOS processes. Preemption, timing and memory pressure also differ
  from a machine, so a concurrency or resource bug can show in one and not in the other.
- **Unverified:** whether distributed actors and the WasmKit runtime work in Embedded Swift;
  whether Embedded Swift code can share a process with the regular Swift runtime (if not, the
  application shell is C, C++ or Objective-C++ behind a C interface).

## Demonstration goals

- A million "processes" of a few hundred bytes each, and a message benchmark between them beside the
  same test on Linux.
- A driver killed while it works (the display, during an animation) and restarted.
- A sandbox violation that does not compile.
- A declarative interface on bare hardware, where a window is an actor and a frame passes to the
  compositor by change of owner.
- Ported C software running in its box: Doom, then an interpreter, then a shell.
- One kernel booting as two different products.
- The same system running as an ordinary Mac application.

## Not decided yet

- The graphics stack and its API. Whatever it is, it has two executors behind one interface, as
  principle 9 requires: Metal when hosted, and one that works on a machine.
- What the system offers AI agents.
- WebAssembly as a third way to run foreign code.

