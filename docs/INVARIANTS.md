# Stable invariants

This is the authoritative list of engineering constraints. The
[project guide](../READ_FIRST_PROJECT_CONTEXT.md) provides a summary.
Update this document when an approved design change alters a constraint.

Rules 1–10 are engineering defaults **(default)**. Rules 11–15 define the boundaries
between hardware, kernel services and applications. See the [architecture index](ARCHITECTURE.md)
for the corresponding implementations.

1. **Dependencies point down.** `Core` never reads a system register or an MMIO address; it calls
   `Arch` and `Drivers`. `Support` imports nothing from the kernel. `Platform` imports only
   `Support`, and `Core` never imports `Platform`. `someOS` imports only `_Concurrency` and
   `_Volatile`; a library of `Libraries/` imports only `_Concurrency`, and a protocol only
   `someOS` and the libraries; a typed domain imports only `someOS`, the protocols and the
   libraries (item 16), and only `Core` imports the domains. Each layer is a Swift module compiled with only the
   modules it may import on its search path, and `make lint` checks the imports and the
   bottom-layer names `Core` must not use.
2. **Embedded Swift only.** Follow the [Swift first rule](#swift-first). No dependency on the
   hosted Swift runtime, Foundation or reflection. Each executable supplies the compiler's
   required C symbols (`memcpy`, `memset`, the allocation hooks) once, with a comment saying
   who calls each one.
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
   of the kernel uses their safe API. A volatile access is made from an address in three places
   only: `Register.swift` (word registers and byte fields), `DeviceRegisters` for a driver domain,
   each within a device's register window, and `SplitQueue`, within the page of RAM reserved for
   the queue, its rings and the memory entries it writes. `PageBuffer` makes a pointer to its own
   pages and lends their bytes only as a span inside a closure; `AttachedBuffer` lends a page
   buffer's. Every unsafe use says what makes it valid. The kernel is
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
   EFI boot requires the final firmware map. Only whole conventional write-back pages of RAM
   outside runtime memory, both loader windows, tree reservations and the bitmap may become free.
   A failed handoff stops the boot before any frame is released.
   No domain is granted the disk the system was loaded from. When the loader could not name it,
   no disk is granted at all (`BootDisk`, `VirtioInventory`).
9. **A hang is a failure.** Every QEMU run in a test has a timeout. Success is an explicit marker on
   the serial port; a missing marker fails the test. A kernel panic prints its reason and powers
   QEMU off, so a failing boot ends instead of hanging.
10. **Pure logic is tested on the host.** Anything in `Support` or in a library of `Libraries/` has
    unit tests that run on macOS with `swift test`, without QEMU.
11. **Hardware is discovered, not assumed.** A driver takes its registers and its interrupts
    from the device tree, by claiming the node its `compatible` string matches, and each node is
    claimed once. A driver that is a typed domain gets them from the kernel, which claims the node
    for it at boot (`DomainDevice`) and hands it capabilities over them. Rule 7 still covers what the device tree does not carry (register offsets, bit
    fields). The only exceptions are what the kernel needs before and while it reads the device
    tree, and they live in one directory, `Kernel/Platforms/<board>`: the early console's
    registers and the conduit of the firmware's power-off call, as named constants that cite the
    board's source, used only until the device tree has given the real value; and where RAM starts
    and where the loader leaves the device tree, in the board's part of the linker script, because
    the kernel has to be linked at an address before it can read anything.
12. **No user interface and no product policy in the kernel.** Windows, input and the shell are
    ordinary domains; what a product starts is decided by its composition root, not by kernel code.
13. **Authority is a capability.** New interfaces take the right to do something as a value handed
    in by the caller. No global namespace, no "current user", no lookup by name that anyone may
    call.
14. **Unchecked code runs in a hardware domain.** C, C++ and any Swift that uses unsafe constructs
    outside the kernel's own fenced types never share the kernel's address space. A box runs at
    EL0 in a tree of its own, from 512 GiB: the kernel's mappings are in it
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
    but `someOS`, the protocols and the libraries, no global or static constant but a literal),
    sees no kernel
    module but `someOS`, and is never built with the kernel's package name, so it cannot forge a
    capability or reach the kernel's link. The compiler does the rest: strict memory safety, Swift
    6's checks of shared state, `~Copyable` capabilities. A protocol, the
    messages of one kind of service in `Protocols/<Name>`, is built in the kernel's package so that
    its messages may carry capabilities, and under the domain rules otherwise; it names no slot and
    no link to the kernel, which lint checks, so it can describe a capability but not make one. A
    library, the pure logic a service and its clients share in
    `Libraries/<Name>`, is built under the same rules with the concurrency runtime alone on its
    search path: it can name no capability.
17. **What lives in a typed domain's arena.** A domain's own objects, tasks and actors live in its
    arena, a heap over one run of page frames: on its thread, its own code, at kernel depth 0 with
    the thread's heap word naming the arena, allocates there, and every kernel entry a domain
    reaches raises the depth (`TypedDomain.asKernel`). A block is freed into the arena that holds
    it. Its jobs run only on its thread: the executor gives a job whose task or actor lies in an
    arena to that domain. Nothing outside the domain points into the arena: a domain's waiting
    tasks are dropped from every channel, clock and device line when it ends, before its arena is
    freed whole. And
    nothing of the kernel's heap is ever in a domain's frame, where an end would leak it: the kernel
    boxes a message on its own heap only as the channel takes it, and moves it out of the box for the
    receiver; an answer of many parts goes into memory the domain brought
    (`KernelServices.collect`).
18. **Who holds a right.** Every capability, a box's handle, an end of a pipe among them, or a typed domain's
    `Console`, `Sender`, `Receiver`, `DeviceRegisters`, `DeviceInterrupt`, `PageAllowance`, `PageBuffer`,
    `AttachedBuffer`, `VirtioDevice` or `MonotonicClock`,
    is a slot in one table (`DomainRegistry`), which records what it reaches and who
    holds it: a domain or the kernel. An operation finds only the slots its caller holds, and a
    closed slot's name never finds a later one (its generation moves on). Sending a message moves
    the slots it carries to the kernel, receiving it moves them to the receiver, and a domain's end
    closes all it holds. A slot is charged to whoever minted it until it
    closes, wherever it travels, and a domain may be charged at most as many as the kernel's code that made
    it says, so what the kernel holds for a domain is bounded.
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
    changes shared state does it as kernel code under a lock (an arena's changes), or the kernel
    checks again when it registers (a channel wait). A stop is for good. A restarted domain keeps its
    holder, and the slots its grant held at its first start are lent to every life and closed only
    when it is dismissed; whatever else a life held closes at that life's end **(default)**.
21. **Which stack a typed domain's code runs on.** Its own code runs on a stack of its own,
    through `SP_EL0`, taken for each life from the thread-stack region; the kernel's code runs on
    the thread's stack, through `SP_EL1`. An exception selects `SP_EL1`, and every kernel entry
    (`TypedDomain.asKernel`) switches to it before it raises the depth, so a domain that fills its
    stack faults alone, whatever it calls next. `SP_EL0` comes back at every return to own code,
    from the interrupt frame or the kernel-stack call, and is not part of a context switch.
22. **Kernel code runs under the kernel lock.** One core at a time holds it, and only that core
    touches the state the kernel keeps by hand. A thread gives it up only to run a typed domain's
    own code or a box at EL0, or while its core waits for an interrupt, and takes it back, at a
    raised depth for own code, before kernel code runs again; a switch hands it to the next thread
    on the same core. Every other lock is taken after it and held for one call, and a core that
    panics stops every other before it prints.
23. **A device interrupt is a wake-up.** A device line a driver domain holds is disabled at the
    controller except between its driver's `next()` and the interrupt that follows. The handler
    disables the line before it completes the interrupt, records it in an atomic set and touches no
    domain; thread context takes the set at its next switch and wakes the waiting task. A domain's
    end forgets its waiting tasks and disables its lines, and a closed slot does the same, so a line
    no domain waits on is at rest.
24. **A device reaches only what it was given.** No typed domain writes an address a device reads
    for DMA: the kernel writes every one, from a page buffer the domain gave up by consuming it, or
    attached to the device, whose memory entries the kernel writes into the queue's page, and keeps
    the device's transport and rings. A buffer the device may write is the kernel's from its
    submission until its domain takes it back from the device; an attached buffer the device may
    read from its attachment until the device's reset, which ends every attachment. The frames of
    either go back to the pool only once the device returned the buffer or was reset: an attached
    buffer's slot that closes earlier leaves its frames with the device's port until the reset;
    `BufferFrames.release` traps otherwise.
25. **A driver's next life starts from a reset device.** A domain that drives a device and is
    started again after a fault is supervised on a fresh grant
    (`Supervisor.start(_:grantingEachLife:)`): each life is a domain of its own, whose end closes
    every slot it held, so the device is reset and its buffers come back before the grant of the
    next life is made. No buffer, request or slot of an earlier life reaches the next, and its
    allowance is whole. The storage domain, which drives no device, is
    supervised the same way. A driver with one life, as the disk is, ends with
    its device reset and its clients' channels closed.
26. **A store's root reaches only durable objects.** Flush both copies of every referenced
    object and map, including all fragments and both fragment lists, before writing the
    superblock. Preserve the two most recent publications. Acknowledge a commit only after
    the subsequent flush. Storage requires a disk that supports flushing. On open, flush
    the recovered state before exposing it. After an interrupted publication, stop accepting
    operations until reopening establishes which root is durable
    (`StoreEngine`, `StoreOpening`, `DiskExtent`).
27. **Formatting requires an explicit grant and a fresh disk marker.** The marker must
    match the location and size of the extent. Remove it only after reading back both
    copies of everything the new store has. Reject all other unrecognized media without modification, including zero-filled
    disks (`FreshMark`, `StorageGrant.mayMakeStore`).
28. **A digest identifies an object.** A session may read, name or link only objects its
    client reached through that session's collection or stored through the session.
    A separate capability held by the same client grants no additional access within the
    session (`SessionState`, `KnownObjects`). A collection capability covers all revisions
    the collection retains.
29. **Collection history is append-only.** Each commit creates a revision after the newest
    one and leaves previous revisions unchanged. Restoring an older revision creates a new
    revision with the selected entries (`Transaction.restore(revision:)`). A collection
    configured without history retains only its newest revision. Client capabilities
    cannot change the retention policy.
30. **Reachable blocks remain allocated.** Reclamation requires a complete traversal of
    both recoverable publications and all session pins. Mark blocks allocated during
    traversal before writing to them. Reuse a freed block only after the publication
    recording its release is durable. Pin objects handed to a session before the next
    client can use the engine. A replacement must preserve the previous pin for any
    traversal already in progress. A traversal error, including the loss of both fragment
    lists, must never free unexamined blocks **(default)**
    (`StoreEngine.reclaim`, `ObjectSpace.marks`, `Pins`, `SessionHold`).
31. **Repair requires a verified duplicate.** A scrub may rewrite a damaged copy only when
    its twin matches the bytes identified by the parent and the destination does not
    overlap other discovered data. A scrub frees nothing and leaves data without a valid
    copy unchanged (`ObjectSpace.examineCopies`). The separate inspection capability
    grants no access to values, names or digests (`StoreInspector`).

## Swift first

Implement native someOS features in Embedded Swift. This includes the loader,
kernel, drivers, services, libraries, application runtime and applications.
Check for reusable Swift code first. For example, a Swift function can export
a C symbol with `@c`, as the [kernel heap](../Kernel/Core/Memory/KernelHeap+RuntimeHooks.swift)
does for `free`.

Keep assembly for machine operations and entry points that require it. Keep C
and C++ adapters as small as the hardware, ABI or toolchain requires. Document
the specific constraint and the Swift alternative considered. Apply the same
rule to inline implementations in headers. Familiarity and convenience alone
are insufficient reasons to introduce another implementation language.

Foreign programs, tests of their ABI, ports of their runtimes and upstream
dependencies can use their own languages. The isolation requirements in rule 14
still apply. Host tools and test harnesses can use their native environments.
