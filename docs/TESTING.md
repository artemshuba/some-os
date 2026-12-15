# Testing

What `make test` runs and what each step proves. `make test` runs the steps below in order and
stops at the first failure; each is a make target that also runs alone. `make help` lists them with
the first sentence of their comment in the Makefile.

The Makefile is the one source of what a step requires: the lines a boot must print are its
variables (`BOOT_MEMORY_LINE`, `TIMER_LINE_START`, the demonstrations' `…_LINE`s) and the recipe
of `test-boot`. This file says what each step is for and how it fails; it does not repeat the lines.

## The steps of `make test`

| Step | What it proves | How it fails |
|---|---|---|
| `test-harness` | The boot test and the exception-log check tell every outcome apart: each is run against a fake QEMU (`Tests/Boot/fake-qemu.sh`) fed chosen output. | The self-test names the case it misjudged. |
| `test-host` | The pure logic in `Support` and in the libraries works, on macOS, with the pinned toolchain (rule 10 of `docs/INVARIANTS.md`). For the store's format (`Tests/LibraryTests/StoreFormat`) that includes a disk that loses its power after every write and every flush, with choices of which unflushed blocks it kept, whole, torn or not at all, and one that refuses each request in turn: the store must open with the last answered commit or the one in progress (rules 26 and 27). Its power is lost up to three times over, with all cuts of the two copies of a superblock and samples of seeded ones of the rest, and it is tried on disks of 1 MiB to 2^48 blocks that take memory only where they were written. Making room (`Reclaim` there) is held against sets of blocks found in the disk's raw bytes by code that shares nothing with the library: nothing reached is free after any call, and exactly what is reached is in use after a quiet cycle. Every kind of call comes between every two steps of a cycle, sessions go on at random beside cycles, the power goes during them and during the cycle of the life after, the disk refuses each request, and a chain of 100,000 objects must be read in at most two reads an object. | A failed expectation with its file and line. |
| `test-store-images` | The bytes that the store's engine writes are the format's. The library's tests write five stores to sparse disk images, up to 1 TiB, with trees of several levels, removed revisions, a thousand publications that make room, an object in pieces and a large value; `Tools/read-store.py`, which shares no code with the library, reads all they reach and must find what each test says. A wrong bit in any block in use must be found. | What the reader found wrong, or the image whose contents differ. |
| `test-hosted-seam` | Everything above `Arch`, the libraries and the protocols included, builds for macOS as Embedded Swift, against the stub `Arch` in `Kernel/Arch/host-stub` (rule 15). Objects only: nothing is linked or run. | A compile error in a module above `Arch`. |
| `test-fixture` | Each source in `Tests/Build/Rejected/` fails to compile with the error its first line names; those in `Rejected/Domain/` fail when built as a typed domain is; those in `Accepted/Domain/` build as one. This is how "a sandbox violation does not compile" is proven. | A fixture that compiled, or failed for another reason. |
| `test-kernels` | Builds the normal kernel, then the twenty self-test kernels (below), `TEST_JOBS` of them at once, 8 by default; each build runs alone inside. Every boot test after it finds its kernel built, and only boots it: the boots stay one at a time, as their timeouts and the display's one-second hold assume an idle machine. | A kernel that does not build. |
| `test-boot` | The normal kernel boots and runs every demonstration: translation, page frames, the timer and its ticks, the second core started and ticking on its own timer, two typed domains running their own code at once on the two cores, a thread made ready while the other core idled running there before that core's next tick, the two twin boxes running at EL0 at once on the two cores, the heap, threads, tasks, boxes, typed domains, channels, contained faults, supervision, the clock, a driver domain over the PL031, woken by its interrupt in two lives, a page buffer passed 100 times between the filler and the checker, and the virtio entropy device driven by a typed domain through page buffers: the virtio line, where each virtio device was found in one pass, and one supervised domain whose first life faults with a page out, which the kernel takes back after resetting the device, and whose next life, on a fresh grant with its allowance whole, makes three fills, each a chain of two segments, waited for at the device's interrupt; the disk domain over virtio-blk and its client, the scribe; the storage domain over the same disk, supervised on a fresh grant, its first life faulting in a commit, and its clients, the author and the reader, which may only read; and the painter, the compositor and the display over virtio-gpu, the display supervised on a fresh grant, its first life faulting after frame 40 of 120 and its second showing the rest. `Tests/Boot/check-virtio.sh` reads QEMU's trace: every setup after feature negotiation, six in all, and the chains each device took: among them the making of a store, a commit cut short, the next life's open and four commits, each flushed before the two copies of its superblock and after, and the GPU's 246 commands and two attachments. It prints every line the recipe expects and `SwiftOS: BOOT PASS`, prints no panic, and takes only the exceptions it should: the timer's interrupts on either core, each returned from but one the second core may be serving when the machine stops, the call that starts the second core (`--cores`), the boxes' own at EL0 (`--boxes`), the typed domains' contained faults, exactly `STORE_DOMAIN_CPU_FAULTS` (`--domain-faults`; `DOMAIN_CPU_FAULTS` for a boot on the null disk, where no commit is made to fault in), and the returns of preempted domains (`--preemption-point`). The first and last words of `.bss` are filled with ones before the CPU starts, so zeroing is checked. The block device's disk is a fresh image from `Tools/disk-image.py`, and after the boot the image must hold the host's 64 KiB at its start and the scribe's 64 KiB at 512 KiB, zeros elsewhere in the first mebibyte, and after it the author's store (`Tests/Boot/check-store.py`). | An outcome other than `pass`, a missing line, an exception the log check does not expect, a virtio trace with other setups or chains, or a disk image other than the one the scribe and the author leave. |
| `test-store` | A value outlives the boot. The normal kernel boots three times on one image: the first boot makes the store and commits the author's document, though the storage domain's first life faults in that commit, and the second finds it and commits the next edition. Each goes back to the first edition at its end, as a new revision, so the third finds that and goes forward from the second. A revision never made is refused, to read and to restore. In each the author is refused its diary through its other collection, and the reader, with the right to read, every change, the diary whose digest it knows, and nothing of the revision it was shown. After each, `Tests/Boot/check-store.py`, over the host's own reader of the format, requires exactly the revisions of that many boots, every object whole, and the store's last block in use. Logs and image in `build/boot-test/store`. | A missing line, or a store with another revision, edition, object or count. |
| `test-large-disk` | The size of the disk is the disk's to say. The normal kernel boots twice on a sparse image of 1 TiB, finds in the second what the first committed, and `check-store.py` requires the revisions of two boots and the last block in use. The image is removed after. | As `test-store`, or a store of another size. |
| `test-unfit-disks` | What is not the storage domain's is left as it is. The normal kernel boots on ten disks: the null disk, one that is read-only, one without `VIRTIO_BLK_F_FLUSH` and one too short, each marked as new but the first; and six copies of a store that `Tests/Boot/unfit-disk.py` changes: one of the format's version 1, one of a later version, one whose newest superblock has two different copies, one on a disk that has grown, a mark with a wrong bit and a mark for another size. Each time the storage domain must say why it opens nothing, the author and the reader find no store, and the boot pass; nothing past the first mebibyte may change, and QEMU's trace may show one write alone, the scribe's. Before that, `disk-image.py keep` must refuse an image of another size than it is asked for, and leave it as it is. | A missing line, a changed byte, or a write. |
| `test-storage-faults` | A storage domain may end anywhere in a commit. A kernel built with `-DSELFTEST_STORAGE_FAULTS` runs the normal round, whose first life faults before the superblock, then three more on the same store: before the first flush, with the superblock on its way to the disk domain, and after the commit but before its answer. `Tests/Boot/check-storage-lives.sh` requires, round by round, that the author repeated its commit in the first two and not in the last two, and `Tests/Boot/check-store.py` that the store holds the revisions of four boots. The disk domain lives through each round, exactly `STORAGE_FAULTS_DOMAIN_CPU_FAULTS` faults are contained, and every page, slot and buffer comes back. | A commit lost or done twice, a next life that does not start or opens the wrong root, or a missing line. |
| `test-storage-limits` | A limit of the store is an error its client gets. A kernel built with `-DSELFTEST_STORAGE_LIMITS` gives the hoarder a store over a whole disk of 12 MiB marked as new, in place of the scribe's and the author's rounds. A storage domain that may make no store is given the disk first, and must leave it. Then the hoarder must be refused one byte and one link more than an object has, the 257th object of a session, the 513th name of a transaction, a second transaction beside a first, a fifth session, and a transaction by a right that says its collection keeps no history; grow a collection to 1024 entries, remove 512 at once, and go back, with an object it was shown before; drop a session with a read on its way and open the next at once, 64 times, and never be refused; fill four transactions on four collections at once and commit them; and fill the store, and be refused a note and a commit. The storage domain must serve to the end, `Tests/Boot/check-store.py` find exactly those commits and no more room than the store keeps back, and the kernel's line says how much heap it took. | A limit that is elsewhere, a storage domain that ends, or a missing line. |
| `test-boot-smp4` | `test-boot` on four cores (`-smp 4`): every line the same, the cores' line saying four. Its logs are in `build/boot-test/pass-smp4`. | As `test-boot`. |
| `test-display` | The normal kernel boots with QEMU's monitor on a socket (`build/boot-test/display/monitor.sock`). `Tests/Boot/check-display.py` waits for the compositor's line that it showed frames 1 to 40 and 41 to 120, each run through one life of the display, and has the monitor take a screenshot (`screendump`, a PPM) while the kernel holds the last frame on the screen for a second. The boot must pass with the kernel's word that the frame the compositor let go of waited for the device's reset, and the screenshot must be the painter's frame 120, which the script draws again: the Swift bird from its curves in `Domains/Painter/SwiftBird.swift`, every pixel wholly inside or outside it exactly and every border pixel within two samples of its coverage, and the bar, full, every pixel exactly. So the frames reached the screen through the display's second life, after its first faulted; a frame before the last leaves track pixels at the bar's right end. | No line or no screenshot within the boot's timeout, an outcome other than `pass`, a screen of another size, a bar pixel or a pixel inside or outside the bird not as drawn, or a border pixel beyond two samples. |
| `test-display-refused` | The normal kernel boots with a GPU whose screen is 800x600. The display refuses it and ends without a fault, so its supervisor starts no next life; the console channel made ahead for that life is closed when the supervisor lets the display go, so the boot goes on: the compositor finds no display, the painter loses the compositor, and every page, buffer and line of the driver domains comes back. | A hang, an outcome other than `pass`, or a missing line. |
| `test-disk-departures` | A kernel built with `-DSELFTEST_DISK_DEPARTURES` runs the disk and the scribe as the normal boot does, then three more rounds whose disk leaves on purpose around the scribe's write: before receiving it, with it received, and with it served on the device. The scribe makes an answer channel for each request and sends its only sender in it, so each time it finds that channel closed and ends with a line; the kernel says after each round that the device and every page came back. The exception log is checked as `test-boot`'s. | A hang, an outcome other than `pass`, a missing line, or an exception the log check does not expect. |
| `test-short-replies` | A kernel built with `-DSELFTEST_SHORT_REPLIES`, whose virtio port tells each domain its device wrote a byte less than it did. Each driver reads only what its device says it wrote (virtio 1.3, 2.7.8.2): the entropy domain finds its page filled short, the disk trusts neither the status of its own read past the end nor that of the scribe's read, and the display, whose screen's information is long enough, finds the response to `RESOURCE_CREATE_2D` short of a header and ends. The boot must pass, with every page, buffer and line back. | A hang, an outcome other than `pass`, or a missing line. |
| `test-boot-max` | The same boot on QEMU's `max` CPU: the boot stub suits a CPU with more address bits and features. | As `test-boot`. |
| `test-panic` | A kernel built to panic is recognized: three ticks, then the reason `deliberate panic for the boot test`, then the power-off. | Another outcome or reason. |
| `test-hang` | A kernel built to halt is recognized as a hang after its banner, with no marker, no panic and no exception. | Any of those seen. |
| `test-trap` | A failed run-time check prints its panic line with the trap's syndrome, at the Swift line that failed. | Another line, syndrome or source line. |
| `test-fault`, `test-fault-null`, `test-fault-write`, `test-fault-execute`, `test-fault-overflow` | Each fault the kernel's mappings make (a read of the closed upper half, a read near address zero, a write to code, a branch to data, a push below the boot stack) prints its panic line with the reason, address and syndrome `Tests/Boot/check-fault.sh` names, and the core QEMU's log says took the fault (a thread runs on any core), takes that one exception and powers off. | `check-fault.sh` names the field that differs. |
| `test-core-fault` | A read near address zero on the second core, as soon as it enables interrupts, is reported from that core's own fault stack: the panic line names core 1, the boot core stops before it prints (no `CORES_NOT_STOPPED_LINE`), and that core takes the exception and powers off. | As the fault tests. |
| `test-thread-overflow` | Recursion on a thread's stack faults in the guard of the first free slot after one idle thread per core and the executor. The expected slot is `QEMU_CORES + 1` (3 with two cores). | As the fault tests. |
| `test-domain-kernel-trap` | A failed check in kernel code running on a typed domain's thread stops the kernel and does not end the domain (rule 19). | The domain ends instead, or another panic. |
| `test-task-switch` | `Scheduler.yield()` from a task panics with `a task cannot block or switch its thread`, in `Scheduler.swift`, before anything changed. | Another outcome or place. |
| `test-stack-starvation` | Typed domains started when no thread stack is left (for the thread, for the domain's own code, for its supervisor) end `not started` and give back everything they were given. | A domain that started, or something not given back. |
| `test-memory` | With 256 MiB the kernel prints the larger memory range the device tree gives, and its page line. | The 128 MiB line, or another page line. |
| `test-second-owner` | Claiming the console's node twice panics with `the device tree has no such device`. | Another outcome. |
| `test-other-controller` | On a machine with a GICv3 the kernel prints its memory line, then refuses the controller it has no driver for, with the same reason. | Another outcome. |
| `test-early-allocation`, `test-interrupt-allocation` | The heap's hooks refuse an allocation before the heap exists and one in an interrupt (rule 4). | Another outcome or reason. |
| `test-boot-stub-exclusives` | `_start` and `arch_core_start`, the only code that runs with translation off, hold no exclusive access and no atomic memory instruction, and the rest of the image holds some, so the pattern still matches. Nothing is booted. | The offending instruction's line. |
| `test-exception-paths` | The kernel's call graph from the vector table's two routines reaches neither the heap's hooks (`posix_memalign`, `free`), nor the scheduler, nor the executor, nor a call through a register (`Tests/Build/exception-paths.sh`). Nothing is booted. | The chain of calls that reached one. |

How the boot test decides `pass`, `panic`, `hang`, `qemu-error` and `no-marker`, and what the
exception-log check sets aside, is in `docs/ARCHITECTURE.md`, "How a boot is judged".

## Outside `make test`

- **`make lint`:** the formatter, `Tests/Lint/source-checks.sh` (layering, who may say `unsafe`,
  single owners, banned words, file length) and `Tests/Lint/boot-strings.sh`, which checks that the
  strings the kernel prints and the tests expect agree.
- **`make test-build-system`:** checks the build in a scratch copy of the tree: an up-to-date tree
  builds nothing; a deleted, added or restored source and a changed flag rebuild; a deleted
  concurrency module rebuilds the runtime; an edit to a box's program reaches the bundle and the
  link; `clean` refuses what it must. Not part of `make test`: it builds the kernel several times.

## The self-test kernels

The kernels that panic, halt, trap or fault on purpose are compile-time variants of the normal
one: `-DSELFTEST_PANIC`, `-DSELFTEST_HANG`, `-DSELFTEST_TRAP`, `-DSELFTEST_SECOND_OWNER`, and the
fault kernels `-DSELFTEST_FAULT`, `_FAULT_NULL`, `_FAULT_WRITE`, `_FAULT_EXECUTE` and
`_FAULT_OVERFLOW`, and `-DSELFTEST_CORE_FAULT`, each with `-DSELFTEST_DELIBERATE_FAULT` beside it, and the kernels
that test the drivers and the storage domain, `-DSELFTEST_DISK_DEPARTURES`,
`-DSELFTEST_SHORT_REPLIES`, `-DSELFTEST_STORAGE_FAULTS` and `-DSELFTEST_STORAGE_LIMITS`. Each is built into
`build/selftest-<name>` by `selftest-kernel-<name>`, from the table `SELFTEST_KERNELS` and its
`SELFTEST_KERNEL_DEFINES_<name>` in the Makefile; `test-kernels` builds them all at once. The kernel reads no `/chosen/bootargs` yet, so nothing is passed to it at
run time.

## Logs, and running one boot by hand

A boot test leaves its logs in `build/boot-test/<name>/`, named after its target without `test-`
(`pass` for `test-boot`): `serial.log` (what the kernel printed), `qemu.log` (every exception each
core took, each "Taking exception" line naming its core as `on CPU n`) and `qemu-stderr.log`. Boots
use two cores by default and four for `test-boot-smp4`. With `-accel tcg,thread=single`, the lines
of one exception stay together. With `--interrupts`, the last hypervisor call needs its own PSCI
confirmation, even when an earlier core start was handled. With `--boxes` on multiple cores the
checker counts each return to EL0 as an entry and each exception from EL0 as an exit. Entries
and exits must balance and the peak must reach two. The twins are the only boxes the boot runs
together. A tick that sees both holders in the kernel's records alone cannot prove this, since
those records also cover the transition into and out of EL0.

For `test-boot` and `test-boot-smp4`, `qemu.log` also includes QEMU's `virtio_mmio_write_offset`,
`virtio_mmio_read` and `virtqueue_pop` events. `Tests/Boot/check-virtio.sh` checks the six device
setups: the entropy device's two, the block device's two, under the scribe and under the storage domain, and the GPU's two, one for each life of the display. Queue selection and sizing must follow
the readback of `FEATURES_OK`, and the queue must be ready before `DRIVER_OK`. The final reset
leaves the device quiet. It then counts the requests each device took by their descriptors, the devices told apart by
their queues in the order they first took one. The
entropy device takes one of a single written descriptor, the first life's page, and three chains of
two, the second life's fills, each the page's two halves. The block device's chains are reads (header,
data and status: two written, one read), writes (one written, two read) and flushes (one of each),
and their order is checked, as the image could not show a flush that is missing or too early: under
the scribe two reads, a write and a flush; under the storage domain the reads of an open, then a
new store and four commits, each the writes of its objects and maps, a flush, the writes of both copies of
its superblock and a flush, with the mark of the new store cleared and flushed after it, and between them the commit that stops at its first flush and the next life's open, which
flushes once, and no flush elsewhere. The GPU takes 246 commands of one read and one written descriptor, three of setup
in each life and two for each of the 120 frames, and two attachments, one in each life, of two read,
the command and the memory entry the kernel wrote, and one written. `Tools/disk-image.py check`
and `Tests/Boot/check-store.py author` then read the image.

To run one by hand:

```sh
sh Tests/Boot/boot-test.sh --expect pass --timeout 10 build/kernel.elf <output dir>
```

The script's header lists its other options: `--expect-reason`, `--expect-line-start`
(repeatable), `--reject-line-start` (repeatable: no line may start so) and `--qemu-arg`
(repeatable, appended to QEMU's command line). A test that expects a panic requires a single
panic prefix at the start of the final line. It rejects `CORES_NOT_STOPPED_LINE`, the warning
printed when another core did not stop in time.
