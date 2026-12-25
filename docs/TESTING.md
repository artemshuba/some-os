# Testing

Use `make test-affected PHASE=dev` while editing and `make test-affected`
before merging. Check the selection against the change and its acceptance
criteria. Run additional targets for any missed dependencies. Use `make help`
to list targets. Each failing step can be rerun independently.

| When | Checks |
| --- | --- |
| During development | Exercise the immediate consumers. Use host tests and one direct boot for unknown code. |
| Before merging | Lint, targeted suites, a normal boot for OS code, focused breakages and relevant build checks. Core and unknown paths retain the full direct and EFI suites. |
| After an approved merge | Compare against the previous main SHA. Run one direct boot for guest changes. |
| Nightly on clean main | `make test lint test-uefi-kernel test-uefi test-uefi-direct`, `make test-build-system` and all of `make test-breakages` |
| Weekly on clean main | `make test-storage-trace` and `make test-storage-boots` |

Scheduling is external. Documentation alone needs lint through branch acceptance.
Aim for one to three minutes during development and five to ten for acceptance.
These are feedback goals. Queue delays and cold builds can exceed them. If a plan is expensive,
use a narrower target while iterating and keep the merge plan intact. The optional
`make test-quick` combines host tests, image checks, one direct boot and
three [focused disk boots](#disk-tests). Avoid stacking it on top of a plan.

The [Makefile](../Makefile) defines the required diagnostics and pass criteria for
each guest, including `BOOT_MEMORY_LINE` and `TIMER_LINE_START`. See the
[agent instructions](../AGENTS.md) for when to run each suite.

## Selecting checks during development

Run `make test-plan` at the repository root to see the changed paths grouped by
reason, the final list of targets and the expected number of QEMU boots.
`make test-affected` reads the current changes again and executes that plan.
The preview never starts tests. Both commands use the same [path rules](../Tools/test-plan.py)
and [phase policy](../Tools/test-policy.py). The default phase is `merge`.

The default comparison starts at the merge base of `HEAD` and the local `main`
branch. The planner also includes staged and unstaged changes, deletions and
untracked files outside Git's ignore rules. A rename contributes both paths.
On a clean `main`, the default plan is empty. Use `BASE=HEAD` for just the
uncommitted work, even on a long-lived branch. Use `BASE=HEAD^` to include
the latest commit. A missing base, unrelated histories or an unresolved index
stop selection.

Save the current main SHA before merging. After acceptance and merge, pass
that SHA as `BASE` with `PHASE=integration`, even for a multi-commit fast-forward.
The integration phase skips documentation and host-only tests. A conflict
resolution that changes code needs acceptance on the resolved tree first.

```sh
make test-plan PHASE=dev BASE=HEAD
make test-affected PHASE=dev BASE=HEAD
make test-plan BASE=main
make test-affected BASE=main
python3 -I Tools/test-plan.py Fonts/SwiftBird.txt Domains/Drivers/Keyboard/Keyboard.swift
```

Explicit file names simulate a change for preview only. Targets from different
areas are combined once. The final list removes checks already covered by
`test`, `test-host` or `test-uefi-kernel`. The table shows merge plans with
default settings. Counts exclude additional builds and deliberate breakages.

| Change | Main coverage | QEMU boots |
| --- | --- | ---: |
| Project documentation | Lint | 0 |
| Console unit tests | Lint and the console host suites | 0 |
| Graphics client or drawing library | Host tests, module checks, graphics, layers, pointer and desktop boots | 17 |
| Font generator or 16/32-pixel strike | Shared glyphs, EFI terminal, graphics and desktop | 20 |
| Other console strike or text logo | Text rendering and EFI terminal | 8 |
| Terminal domain | Text rendering, EFI terminal and session lifetime | 10 |
| Keyboard layout or keyboard domain | Input, pointer, desktop, EFI terminal and session lifetime | 24 |
| Kernel console session | Console host suites and all EFI product tests | 51 |
| Display driver or screen protocol | Normal boot, direct display, graphics, layers, pointer, desktop, short replies and EFI product tests | 72 |
| Network link, Ethernet, TCP and IPv4 service | Host logic, four direct network boots and the EFI site | 5 |
| HTTP library | Host tests, module checks and the EFI site | 1 |
| Shared VirtIO transport | Full direct and EFI suites | See `make test-plan` |
| Swift application or its runtime | Normal boot, `test-swift-apps`, console host suites and EFI product tests | 53 |
| Program disk tool or an installed program | Lint, host tests, `test-program-disk`, `test-installed-programs` and `test-shared-disk` | 10 |
| Storage engine | Full direct integration boot, storage tests and every test with a data disk | 58 |
| Commands in the root `test-store` recipe alone | Three disk boots on a shared image | 3 |
| Commands in the root `test-boot` recipe alone | Normal and four-core boots | 2 |
| Memory, scheduling, exceptions, core synchronization or unknown paths | Direct suite, EFI product, loader and direct-kernel refusal | See `make test-plan` |

These are base inventory examples. The preview includes any additional
consumers registered on the current branch.

For the root `Makefile`, Git comparisons can narrow the plan to individual
test recipes. The [planner](../Tools/test-plan.py) recognizes a fixed set
of single-target rules with one-line headers and tab-indented commands.
The planner checks the merge base, `HEAD`, the index and the working tree.
It also recognizes feature registration for layers, networking and Swift
applications when the checkout declares the matching tests. It compares
the remaining build rules and boot code across all four snapshots. Shared
flags, changes to scheduler startup and ambiguous edits retain full coverage.
Supplying just the path `Makefile` or `KernelMain.swift` also keeps full coverage.

For these recipe-only changes, the planner keeps a changed rule even when
another target covers the same cases.
For example, `test-uefi-kernel` calls the terminal tests in `Loader/Makefile`.
If the root `test-terminal` recipe changed too, the plan includes both.
Boot counts assume each recipe still starts its usual number of guests.

Every nonempty merge plan includes lint. `test-console-host` runs the raster text,
keyboard layout and console line suites. Changes to domain code can also
require `test-fixture` and `test-hosted-seam`. These checks start no guests.

Run selection in the checkout with Git history. Plans use `make` by default.
The optional local Git setting `someos.testRunner` names a command that accepts
Make arguments and returns their exit status. It handles every nonempty plan,
including lint and host tests. Each target and the optional `ONLY=...` assignment
is a separate argument. A command failure stops the run. With no changes
nothing runs.

Feature registrations with their own new or edited cases run those cases
at acceptance. Other changes select edited cases and existing cases whose
`file:` field names an edited source. Editing selection tests includes the
planner cases. An unknown path retains subject coverage even alongside a
feature registration. An empty set omits the target entirely. Run additional cases
with `make test-breakages ONLY="case-a case-b"` for indirect dependencies.
Kernel build scripts, the build-system test and unrecognized structural changes to the root
Makefile select `test-build-system`. The scratch build omits the host package and
loader, so their changes use host and EFI checks respectively. Editing only
recognized test commands keeps the focused recipe checks.

Path rules describe known consumers. A new dependency can require more checks.
Keep the [selection tests](../Tests/Build/test-plan-test.py) in step with the
source tree and run `make test-selection` without QEMU.

For a new direct test, add its target to the Makefile suite and put its number
of QEMU starts in `Tests/Build/guests/<target>.txt`. For example,
[`test-swift-apps.txt`](../Tests/Build/guests/test-swift-apps.txt) declares one.
Keep ordered boots together in one target. Register the affected paths and
check selection for each consumer. The planner sums the direct and EFI groups
separately. The inventory test compares the direct group with the Makefile and
rejects missing and duplicate registrations.

## Shared integration

The commands above also work for a single branch. A team using an external
queue can share acceptance across a small group of compatible changes.

1. Each author submits a clean commit, its comparison base, any parent submissions,
   review notes, focused results and required extra targets or cases. Later edits
   need a new submission. Review all commits that would enter main.
2. One integrator records the current main SHA and assembles the proposed commits
   in an isolated checkout. Resolve conflicts and review the resolution before
   starting tests. A blocked change can wait while independent work proceeds.
3. Check the combined diff against that SHA and each feature against its own base.
   Include the union of required checks, including explicit cases and indirect
   consumers. Share a run only when the target, options and inputs agree.
   A missing check or failed run blocks the candidate. Keep the logs when
   investigating a failure. Check any reduced group separately before merging.
4. With maintainer approval for that exact result, fast-forward main to the
   tested commit and run the integration phase against the saved SHA. If main
   moved first, prepare a new candidate. Resolve a failed integration before
   advancing main again. Publishing is a separate decision.

## EFI image and handoff

`make test-keyboard` runs four EFI boots. The first two send QEMU monitor key events
to the guest, using a file for serial output so PL011 cannot supply input. They check
Shift, Backspace, an ignored shortcut, `version` twice in a row, `help` and `shutdown` across multiple queue
refills. The third boot attaches a tablet alone without a GPU and requires the serial
command suite without a keyboard or display diagnostic. The fourth reverses the order of the two devices,
corrects a serial typo from the keyboard and shuts down through serial. Host tests
cover the printable US layout, modifiers, releases, repeats and malformed events.

`make test-terminal` compares QEMU screen captures with the original BDF rows and
the expected RGB palette. It exercises 640×480, 1280×720, 1441×901, 1920×1080
and 3840×2160. It compares all 14 logo rows and the six fields with the selected
hardware profile, including four CPUs in the odd-sized mode. After editing a
command and running `help`, the test repeats the panel with `about` and checks
the new prompt. The 640×480 case scrolls the logo off the screen. At 1280×720, 128 consecutive
`version` requests check that a burst of replies leaves the last command response
and prompt visible. Three more boots check serial operation when two 4K buffers cannot fit
in 128 MiB, when a mode exceeds the supported width and when no GPU is attached.
The firmware can stop before loader entry for modes below 80×25 firmware cells.

`make test-session` boots a separate EFI composition with a keyboard and a 640×480
GPU. Its first session runs programs that read, compute and write without end from one
prompt: a command pasted with its answer and the next command, line endings split between
owners, Ctrl+D, Ctrl+C while a program waits, computes or writes, both keys from serial and from the
keyboard, and more than 4 KiB typed ahead. The same session joins two, three and four commands by bars,
types for the first of them, ends its input, stops them while either end waits, lets an endless writer
lose its reader unnoticed and tells a status of 141 that a program chose itself, and a failure of either
command or of both. It is refused a joined
command it does not know, one that reads nothing, a built-in, a missing and a fifth command, and finds a
quoted bar in a word. It catches
[a right checked for the first command alone](../Tests/Breakages/shell-checks-only-the-first-stage.txt) and
[every 141 kept quiet](../Tests/Breakages/pipeline-hides-every-reader-gone-status.txt). With the stacks held,
two joined commands are refused as a whole, whether the second took the last stack or none was left,
which catches [a refusal told as a cancel](../Tests/Breakages/group-refusal-reads-as-a-cancel.txt). `CommandTests`
catches [a quoted bar that splits](../Tests/Breakages/shell-splits-at-a-quoted-bar.txt). Another
pastes commands behind a program that fails and behind a fault of the interpreter, and requires that
only what is typed at the next prompt runs. During this paste the interpreter faults without
requesting shutdown, since the host can act on a request while its sender is still alive.
The other sessions exercise surface refusal, a silent terminal, a full stream and a stalled
presentation. The build checks the linked `swift-apps` inventory before boot.
The [test peer](../Tests/Guest/Peers/ShellPeer.swift) requests the bundled
`hello` directly. Other sessions withhold launch, summary or shutdown from
ordinary commands, and `help` still lists what they withhold. One peer asks for two programs in
one batch. The second is refused while the first waits to be joined, and so is a Ctrl+C that comes
after its exit. In a session of its own it is refused by the ordinary loop, which reads it once the
first was joined. Another program waits with its output and its diagnostics full, and both are shown
whole, or up to where it was stopped. At idle boundaries the guest drains pending frames and
compares live holdings. Consecutive holder numbers rule out even a short-lived
child on refusal. The host checks a failing child's output and status before
the next prompt and successful launch.

The [guest](../Tests/UEFI/ShellChecks.swift) also faults with a partial line,
a queued shutdown, a blocked foreground writer or two joined programs that both wait to read. A box the
session knows nothing of keeps running meanwhile. It checks an old channel
after replacement and separately observes a queued request after sender loss.
It exercises the actual restart window, stops before a replacement's greeting
and checks permanent exit. A fault before readiness must end the first life
without granting a second. The final session withholds Shell readiness and checks the one-second
budget, diagnostic and complete stop without a prompt or normal shutdown reply.
The host checks a long line, multiple commands in one paste, real `version` replies
and the absence of output from any command after shutdown. The guest warms eighteen
reusable stack mappings and compares slots, stacks,
child identifiers, page use and live heap at warmed stops. It checks device
reset and IRQs before reusing the ports, then releases the ring pages and reports
retained heap growth separately.

A second boot of the same image has 768 MiB, enough to back all 32,768 thread stacks. The
fixture holds every one, asks for `version` and requires the typed refusal with no change in live
holdings, then returns one stack and runs the command, three times over. Before each run it
starts a group of two stages on that one stack: the last stage takes it and the first finds none,
so the group must stop the started box before it runs, and give back all it took. Only the first
refusal and the first group may grow the kernel heap, for a table the kernel keeps. The check catches
[a started stage left running](../Tests/Breakages/program-group-runs-on-after-a-refusal.txt).

`make test-site` boots the product's test build with a network card and checks its
[web site](architecture/Networking.md#checks-of-the-site) from the host, through faults of the
web server and the network driver, to the stop at `shutdown`.

Run `make test-uefi-kernel` separately from the direct suite. It includes
`test-keyboard`, `test-terminal`, `test-session`, `test-data-disk`, `test-installed-programs`, `test-site` and
`test-site-publication`, which serves the [published site](architecture/Networking.md#checks-of-the-site) from
the store of a data disk in seven boots, `test-site-publisher`, which publishes sites to the running product
in four, `test-site-faults`, which breaks the domains around publications and cuts the power in three more, and
`test-shared-disk`, which has the site and the installed programs share one disk in four.
It starts with `test-efi-inputs`, which builds both EFI kernels without a guest: each must bundle its
profile's programs (`Tests/Programs/check-bundle.py`), and `Tests/Build/check-core-inputs.py` reads the
record beside each `Core` object. Both the compiler arguments and the hashed dependencies
must contain exactly the interactive `System/` files. Neither EFI image may use a guest
scenario or search the guest module directory. The ordinary `test-boot` checks the
direct source set, including its guest scenarios, against the same record format.
Its third part, `test-uefi-memory`, checks the persistent kernel with no keyboard attached. Both 128 and 256 MiB guests
start on writable disks with a fresh variable store. The harness waits for both CPUs to
tick, reads the version and prompt, sends `version` twice, `about`, `help`, an unknown command,
the unlisted demo `hello`, another `version`, `greet` with several operands, `count` with one it does not take and `shutdown`. Each reply must end at
a new prompt before the next request. Then a `greet`, its answer and a `version` arrive in one paste.
The normal image prints only a program's own output, and its status when that is not zero. The instrumented
image also prints a zero status from `HardwareDomain.join()`. Built-ins produce no exit report.
The last boot runs `Tools/run-uefi.py --no-network` on a pseudo-terminal. The prompt must appear
without a network startup message. Ctrl+C must stop a waiting `greet` and leave QEMU running.
The `shutdown` command must end the launcher with status zero.
[BoxTurnoverDemonstration](../Tests/Guest/Boot/BoxTurnoverDemonstration.swift) checks
resource reclamation across 300 launches in the direct suite. The machine must shut
down via PSCI. The complete disk digest must be unchanged.

Two instrumented boots reserve a sentinel page just above the slots. The test kernel fills
and returns a 16 MiB run before starting the heap, reports boot table use, then sleeps and
wakes three times. The harness reads physical memory through QEMU, verifies the sentinel
and independently computes free pages from the captured EFI map, FDT and bitmap size.
An invalid header must stop the kernel during adoption. `make test-breakages ONLY=uefi-contiguous`
checks that ignoring holes in RAM fails `test-uefi-memory`. Host tests exercise synthetic map strides,
fragments, exclusions, bad fields, partial pages and the line editor.

`make test-data-disk` boots the interactive kernel six times with a second disk. A disk of zeros and one
with the mark of a new store must show `No store`, and a read-only store `Unusable`. A store that the
library's host tests wrote must open with the disk attached after the boot disk and before it. The two
addresses in the `virtio:` line must then change places. A loader built to leave the boot disk unnamed must leave
the kernel with no disk. Both disks' digests must stay the same in every boot. It catches
[a granted boot disk](../Tests/Breakages/boot-disk-is-granted.txt),
[a disk granted beside an unnamed one](../Tests/Breakages/unnamed-boot-disk-is-granted.txt) and
[a store made unasked](../Tests/Breakages/data-disk-is-formatted.txt). Host tests cover the loader's reading of the
device path (`DevicePathNodeTests`, in `make test-uefi`).

`make test-installed-programs` runs `stamp`, which no kernel carries, on one build of the interactive
kernel. Two disks have two builds of it, and each must print its own number. A third has it under several names, most
with a defect the host's tool makes for tests: no image, a short one, another byte, no ELF file, one byte too many.
Each must be refused with its reason, and a sound program must run after it. A line with a program that is missing or broken must start none of the others. The refusal of a second image is repeated more often than the programs
domain has pages for, so a kept image shows. In the fourth boot QEMU stops the disk's traffic while the system
runs. Ctrl+C must bring the prompt back from `help` and from a launch, with nothing typed before it, with a turn's
reading and with more than the session keeps. A launch is refused when too many questions wait. Once the disk
answers again the program must run, then the commands pasted behind it in their order, and `shutdown` must end the
domains of a disk that does not. Two more boots have no data disk and one without a
store: `stamp` is then unknown. Every boot with a store must end with all pages, slots and stacks returned and
both disks unchanged. It catches [an image that is not checked](../Tests/Breakages/installed-image-skips-digest.txt),
[a line that runs without its broken program](../Tests/Breakages/broken-program-spares-its-line.txt),
[domains left running at power-off](../Tests/Breakages/installed-programs-outlive-shutdown.txt),
[a shell that waits for the disk](../Tests/Breakages/stalled-disk-holds-the-shell.txt) and
[a Ctrl+C left behind what was typed](../Tests/Breakages/waiting-launch-stops-reading.txt).
`make test-console-writers` checks that [the profile decides](../Tests/Breakages/installed-launch-ignores-profile.txt).

`make test-shared-disk` has the web server, the publisher and the programs domain share one storage domain. In the
first of four boots `stamp` runs repeatedly while four clients read a 3 MiB file at least twelve times in total
and the site is updated. The host must send at least one command and receive its output and the next prompt
between the first and last nonempty reads of a single response. Each response must contain one version of
the file, and `shutdown` with a response under way must return the
resources of all services without waiting for the disk. The second boot has no network card and must still run
`stamp`. In the third the disk stops answering a client and a launch, and the stop must take the time of one wait
and return everything all the same. In the fourth the storage domain faults four times, thrice while nobody asks for a
program, and `stamp` must run in its fifth life. The start times are printed and not judged. It catches
[programs that end with the network](../Tests/Breakages/programs-stop-with-the-network.txt),
[rights the kernel keeps after their holders](../Tests/Breakages/site-outlives-its-disk-right.txt) and
[a programs domain that misses a later life](../Tests/Breakages/programs-lose-a-later-life.txt).

Run `make test-image-extent` when changing the early image mapping or the EFI slot.
It relinks the same objects into disposable kernels for direct and EFI entry. Each profile
boots below and exactly at 2 MiB, with executable code crossing the boundary, with a guard
starting there and with writable data crossing it in a full 4 MiB image. Each boot checks
the kernel's live permission audit, page ownership and shutdown. A mismatched EFI note must
stop the loader. The linker must reject an overlapping tree, an extra page and a short table
pool. The corresponding breakages are `image-leaf-read-only`, `image-pool-too-small` and
`image-slot-cut-short`. These fixtures add padding to the ordinary kernels. Once either
linked span reaches 2 MiB, use a reduced test profile for its smaller cases. The fixture
fails explicitly at that point so the below-boundary coverage cannot silently disappear.

Run `make test-uefi` separately for the independent handoff fixture. It builds in `build/uefi` with the same Swift toolchain.
Host Swift tests cover short reads, early EOF, invalid ELF fields, truncation, a shared RW
page and late errors before any destination write. The direct kernel's zero-initialized TLS,
RELRO and stack annotations must add no loads. Initialized TLS and an executable stack are
refused. The image reader checks both GPTs, the FAT copies, cluster chains and file bytes.
A second creation must refuse the existing disk. A file padded to 16 MiB must boot. One
more byte must make the image writer refuse the file before publishing the disk.

The guest tests use fresh EDK II variables, a disposable disk and a deadline for each boot.
The normal runs require ordered loader and kernel diagnostics, PSCI shutdown and the copied
FDT's device and memory properties. The complete disk digest must stay the same after each
boot, read-only at 128 MiB of RAM and writable at 256 MiB. The fixture reads the registers at the boot
disk's address and requires a VirtIO block device there. It checks the gap after
code, all bytes following its data word to the end of the image slot, and all 4056 reserved
header bytes. Run `make test-breakages ONLY="uefi-header-padding uefi-partial-zero"` to
prove that the fixture catches a nonzero reserved word and a partially cleared slot.

Other runs omit the application or kernel, change the note version, omit the note, occupy a
slot, reduce map or FDT capacity, damage the handoff header, poison memory, check adjacent
pages and deliberately skip zeroing. One stale exit key must recover on the next attempt.
Continual stale keys must stop with the expected reason at the expected instruction, checked
through the monitor. A timeout is always a failure.

Run `make test-uefi-direct` to build the actual direct-boot kernel, put it on a temporary
EFI disk and check for the loader's incompatible-kernel refusal before handoff. This separate
check keeps the normal firmware suite independent of the direct build.

## The steps of `make test`

| Step | What it proves | How it fails |
|---|---|---|
| `test-harness` | The boot test and the exception-log check tell every outcome apart: each is run against a fake QEMU (`Tests/Boot/fake-qemu.sh`) fed chosen output. So does the tool of `make test-breakages` (below), on a small tree of its own (`Tests/Build/breakages-test.py`). The product test's reader must find the same replies however the serial port divides them (`Tests/UEFI/product-test.py`). | The self-test names the case it misjudged. |
| `test-host` | The pure logic in `Support` and in the libraries works, on macOS, with the pinned toolchain (rule 10 of `docs/INVARIANTS.md`). A console channel, a supervisor and a device's line take random steps beside a plain model of the threads and tasks that use them (`RandomSteps` in `Tests/SupportTests`): nobody may be left asleep, nothing lost, no life start after a stop; a failure names its seed and the fewest steps that show it. For the store's format (`Tests/LibraryTests/StoreFormat`) that includes a disk that loses its power after every write and every flush, with choices of which unflushed blocks it kept, whole, torn or not at all, and one that refuses each request in turn: the store must open with the last answered commit or the one in progress (rules 26 and 27). Opening and making a store are tried on their own (`Opening` there). Up to three things of a store go bad, 4,000 times: it must open as it was, or be refused and not written to. The power goes at every write while a store is made or mended, and again while the next opening finishes that: the same store must come of it. The disk answers any one of those writes and does not keep it: opening must write it again or refuse. Its power is lost up to three times over, with all cuts of the two copies of a superblock and samples of seeded ones of the rest, and it is tried on disks of 1 MiB to 2^48 blocks that take memory only where they were written. Large values (`LargeValues` there) are held against arrays of bytes under seeded writes, cuts, renames, snapshots, commits and steps of making room, and one of 1 GiB is written, read whole and edited. Making room (`Reclaim` there) is held against sets of blocks found in the disk's raw bytes by code that shares nothing with the library: nothing reached is free after any call, and exactly what is reached is in use after a quiet cycle. Every kind of call comes between every two steps of a cycle, sessions go on at random beside cycles, the power goes during them and during the cycle of the life after, the disk refuses each request, and a chain of 100,000 objects must be read in at most two reads an object. Objects in pieces are stored where no two free blocks lie side by side: at random beside cycles, with the power lost after every write, without room for the list of the pieces, and with lists that are broken or name other blocks. Last, 24 short traces of random steps (`Trace` there) go the way of `test-storage-trace` below, and a disk that forgets what it was told to flush must be found out by them, in a few steps. | A failed expectation with its file and line. |
| `test-site-format` | The host writes a publication of the site as the guest's reader expects it: both are held to one fixture (`Tests/LibraryTests/SiteFormat/Fixtures`). Published pages refer to the versioned paths of the files they come with. Against a guest that follows a script, the publishing tool must not take somebody else's change for its own when an answer is lost, and must refuse a number that no revision has before it asks anything. | The request or the path that differs, or what the tool said. |
| `test-store-images` | The bytes that the store's engine writes are the format's. The library's tests write six stores to sparse disk images, up to 1 TiB, with trees of several levels, removed revisions, a thousand publications that make room, objects in pieces, made by hand and by the engine, and large values, one of them changed, cut off and renamed; `Tools/read-store.py`, which shares no code with the library, reads all they reach and must find what each test says. A wrong bit in any block in use must be found. | What the reader found wrong, or the image whose contents differ. |
| `test-program-disk` | A program reaches a data disk whole. `make program-disk` makes a disk and installs two builds of `stamp` on it, one after the other. After each, `Tests/ToolTests/check-program-disk.py` decodes the store with `Tools/read-store.py` and the manifest by itself, and requires one program with the bytes of the ELF file it was given. | Another entry, size or digest, or an old build that is still listed. |
| `test-hosted-seam` | Both Core profiles and their dependencies build for macOS as Embedded Swift, against the stub `Arch` in `Kernel/Arch/host-stub` (rule 15). Objects only: nothing is linked or run. | A compile error in a module above `Arch`. |
| `test-fixture` | Each source in `Tests/Build/Rejected/` fails to compile with the error its first line names; those in `Rejected/Domain/` fail when built as a typed domain is; those in `Accepted/Domain/` build as one. Those in `Rejected/Product/` fail against the modules the EFI kernels' `Core` sees, although the direct build beside them holds every guest domain's module; those in `Accepted/Product/` build against them. This is how "a sandbox violation does not compile" is proven. | A fixture that compiled, or failed for another reason. |
| `test-kernels` | Builds the normal kernel, then the self-test kernels (below), `TEST_JOBS` of them at once, 8 by default; each build runs alone inside. Every boot test after it finds its kernel built, and only boots it: the boots stay one at a time, as their timeouts and the display's one-second hold assume an idle machine. | A kernel that does not build. |
| `test-boot` | The direct kernel carries the direct programs and no other (`Tests/Programs/check-bundle.py`), and completes initialization, demonstrations and shutdown on a fresh disk. See [direct boot checks](#direct-boot-checks). | Missing output, unexpected exceptions, incorrect VirtIO ordering, incorrect disk contents or an outcome other than `pass`. |
| `test-boot-smp4` | `test-boot` on four cores (`-smp 4`): every line the same, the cores' line saying four. Its logs are in `build/boot-test/pass-smp4`. | As `test-boot`. |
| `test-store` | A value outlives the boot. The normal kernel boots three times on one image: the first boot makes the store and commits the author's document, though the storage domain's first life faults in that commit, and the second finds it and commits the next edition. Each goes back to the first edition at its end, as a new revision, so the third finds that and goes forward from the second. A revision never made is refused, to read and to restore. In each the author is refused its diary through its other collection, and the reader, with the right to read, every change, the diary whose digest it knows, and nothing of the revision it was shown. After each, `Tests/Boot/check-store.py`, over the host's own reader of the format, requires exactly the revisions of that many boots, every object whole, and the store's last block in use. Logs and image in `build/boot-test/store`. | A missing line, or a store with another revision, edition, object or count. |
| `test-large-disk` | The size of the disk is the disk's to say. The normal kernel boots twice on a sparse image of 1 TiB, finds in the second what the first committed, and `check-store.py` requires the revisions of two boots and the last block in use. The image is removed after. | As `test-store`, or a store of another size. |
| `test-unfit-disks` | [Storage-only boots](#storage-only-boots) exercise ten refusal cases and one valid store using the normal kernel. | Wrong reason, missing evidence, unexpected exception, unreleased resources or any write on refusal. |
| `test-storage-faults` | A storage domain may end anywhere in a commit. A kernel built with `-DSELFTEST_STORAGE_FAULTS` runs the normal round, whose first life faults before the superblock, then three more on the same store: before the first flush, with the superblock on its way to the disk domain, and after the commit but before its answer. `Tests/Boot/check-storage-lives.sh` requires, round by round, that the author repeated its commit in the first two and not in the last two, and `Tests/Boot/check-store.py` that the store holds the revisions of four boots. The disk domain lives through each round, exactly `STORAGE_FAULTS_DOMAIN_CPU_FAULTS` faults are contained, and every page, slot and buffer comes back. | A commit lost or done twice, a next life that does not start or opens the wrong root, or a missing line. |
| `test-storage-limits` | A limit of the store is an error its client gets. A kernel built with `-DSELFTEST_STORAGE_LIMITS` gives the hoarder a store over a whole disk of 52 MiB marked as new, in place of the scribe's and the author's rounds. A storage domain that may make no store is given the disk first, and must leave it. Then the hoarder must be refused one byte and one link more than an object has, the 257th object of a session, the 513th name of a transaction, a second transaction beside a first, a fifth session, and a transaction by a right that says its collection keeps no history; grow a collection to 1024 entries, remove 512 at once, and go back, with an object it was shown before; drop a session with a read on its way and open the next at once, 64 times, and never be refused; and fill four transactions on four collections at once, have each of their 2,048 names stand for a large value written twice, for which the disk has no room until some is made, and commit them. The storage domain must serve to the end, `Tests/Boot/check-store.py` find exactly those commits, and the kernel's line says how much heap it took. | A limit that is elsewhere, a storage domain that ends, or a missing line. |
| `test-storage-space` | A small store goes on for as long as its clients replace or remove what they keep. A kernel built with `-DSELFTEST_STORAGE_SPACE` gives the churner a store over a whole disk of 4 MiB, in four rounds. In each, two tasks make 60 commits each, one to a collection with history and one to one without, beside a snapshot; then the churner fills the store until it is told `.full`, removes six leaves one by one there under a snapshot that keeps them, finds no room for as many, lets the snapshot go and finds some, gives up a wait for room, has a snapshot opened while it waits again, stores a leaf in a transaction that stays open through a whole cycle and finds it after the next, and removes every leaf. In the first three rounds the storage domain's first life faults while it makes room: at step 1, at step 333, and while a client waits. The churner requires after every commit and every end that the revision is the one that had to come; `Tests/Boot/check-store.py churner` requires 240 commits in the ledger, each kept revision with its own page, and no leaf. Beside it the inspector has the store read twice in each round, must find it whole, and in one at least must ask anew after a scrub gave way to making room. Exactly `STORAGE_SPACE_DOMAIN_CPU_FAULTS` faults are contained. | A commit lost or done twice, a full store that takes no removal, a wait that never ends, or a missing line. |
| `test-storage-pieces` | Free blocks that lie apart are as good as others. The library's tests write an image of a store with a note between any two free blocks and two values in pieces, one of 16; the normal kernel boots on it `STORAGE_PIECES_BOOT_COUNT` times, 5, and makes room in some of them. Then `Tests/Boot/check-store.py holed-author` requires 15 commits, the author's text in pieces, and all that the image held before. Logs and image in `build/boot-test/storage-pieces`. | A boot that fails, no room made, a text that is not in pieces, or a changed value. |
| `test-large-values` | A value may be larger than any object, and than the memory of all who touch it. A kernel built with `-DSELFTEST_LARGE_VALUES` gives the streamer a store over a whole disk of 40 MiB, in four rounds of one commit each. For an odd one it writes 16 pieces 42 times over in one transaction, more than the disk holds, and drops that, then commits a film of 17,011,474 bytes, 261 pieces, through one session. For an even one it is refused a wrong kind of key, a write and a cut past the end, more bytes than its pages hold, and names that are not there; changes the film, goes back and finds it as it was; gives up a write, which must be done whole or not at all; and changes, cuts off, lengthens and renames the film in one commit, beside a snapshot that keeps it. The storage domain's first life faults at step 20 of making room, in the second round with the superblock on its way, and in the fourth before it. After each round the streamer reads every byte, and after the last `Tests/Boot/check-store.py` does, of every revision that is left. Logs and image in `build/boot-test/large-values`. | A byte that differs, both names or neither, a commit lost or done twice, or a missing line. |
| `test-storage-recovery` | What the disk spoiled is found, and written again where there is another copy. The library's tests write an image of a store with values in pieces and a large one; `Tests/Boot/damage-store.py damage` changes one bit in one copy of every superblock, map, tree node, root and list of pieces in use, the first of one and the second of the next, and in one piece of the large value, which has no other copy. A kernel built with `-DSELFTEST_STORAGE_RECOVERY` starts the inspector alone with the storage domain, and then beside the author and the reader, while the storage domain's first life faults in a commit. The first time the inspector must count exactly the copies that were damaged, the superblocks' left out, which opening the store writes again, and the lost piece with its block; later no bad copy, and the same loss. In each it also gives a scrub up and asks again. Then `damage-store.py check` requires every damaged object to be in both copies as it was, the lost piece to be as the damage left it, and, with that piece put back in memory, the host's reader to find the whole store with all it held. Logs and image in `build/boot-test/storage-recovery`. | Another count or block, a copy that is still bad, a value written over, a client that does not go on, or a missing line. |
| `test-storage-replay` | The store does in the kernel what its library does on the host. The library's tests write an image of a store that holds four traces, each 300 random steps in four sessions on four collections, after doing each on the simulated disk. A kernel built with `-DSELFTEST_STORAGE_REPLAY` gives the replayer (`Tests/Guest/Domains/Replayer`) one in each of four rounds, with the right to read the traces and to write four collections of its own, on a disk so small that room has to be made. The storage domain's first life faults in the middle of each: in commit 20 with its superblock on its way, at step 100 of making room, in commit 25 before its first flush, and after commit 15 before its answer. The replayer holds every answer against the same model as the tests on the host, and reads every revision that is left at the end. Then `Tests/Boot/check-store.py replayer` requires each collection at the revision the replayer said, and every copy of everything whole. Logs and image in `build/boot-test/storage-replay`. | The replayer's line with the number of the step that went wrong and what did, a collection at another revision, or a missing line. |
| `test-desktop` | [Graphics](#graphics) checks a two-window workspace and the product command bundle in seven direct boots. | Wrong foreground pixels, lost focus, a stuck window, changed scanout after recovery or leaked resources. |
| `test-pointer` | [Graphics](#graphics) checks relative, absolute and keyboard-only input in three boots. | Wrong capture, focus, recovery or resource return. |
| `test-layers` | [Graphics](#graphics) checks static and animated layers through a driver restart in two boots. | Wrong damage, pixels, ownership, frame count or resource return. |
| `test-graphics` | [Graphics](#graphics) checks five focused boots including the final scanout. | A wrong pixel, missing acknowledgement, false success, guest exception or retained resource. |
| `test-display` | The normal kernel boots with QEMU's monitor on a socket (`build/boot-test/display/monitor.sock`). `Tests/Boot/check-display.py` waits for the compositor's line that it showed frames 1 to 40 and 41 to 120, each run through one life of the display, and has the monitor take a screenshot (`screendump`, a PPM) while the kernel holds the last frame on the screen for a second. The boot must pass with the kernel's word that the frame the compositor let go of waited for the device's reset, and the screenshot must be the painter's frame 120, which the script draws again: the Swift bird from its curves in `Tests/Guest/Domains/Painter/SwiftBird.swift`, every pixel wholly inside or outside it exactly and every border pixel within two samples of its coverage, and the bar, full, every pixel exactly. So the frames reached the screen through the display's second life, after its first faulted; a frame before the last leaves track pixels at the bar's right end. | No line or no screenshot within the boot's timeout, an outcome other than `pass`, a screen of another size, a bar pixel or a pixel inside or outside the bird not as drawn, or a border pixel beyond two samples. |
| `test-display-refused` | The normal kernel boots with a GPU whose screen is 800x600. The display refuses it and ends without a fault, so its supervisor starts no next life; the console channel made ahead for that life is closed when the supervisor lets the display go, so the boot goes on: the compositor finds no display, the painter loses the compositor, and every page, buffer and line of the driver domains comes back. | A hang, an outcome other than `pass`, or a missing line. |
| `test-disk-departures` | A kernel built with `-DSELFTEST_DISK_DEPARTURES` runs the disk and the scribe as the normal boot does, then three more rounds whose disk leaves on purpose around the scribe's write: before receiving it, with it received, and with it served on the device. The scribe makes an answer channel for each request and sends its only sender in it, so each time it finds that channel closed and ends with a line; the kernel says after each round that the device and every page came back. The exception log is checked as `test-boot`'s. | A hang, an outcome other than `pass`, a missing line, or an exception the log check does not expect. |
| `test-net` | [Two Ethernet boots](architecture/Networking.md) with different MAC addresses and device orders. The host checks complete frames independently. The guest checks partial setup, IRQ waits, simultaneous heads, overload, closing RX alone and a fresh grant after reset. Each boot repeats ARP, ICMP and UDP across a driver restart with controlled expiry and an idle retry. | A missing or wrong packet, deadline, incorrect resource balance or unexpected exception. |
| `test-tcp` | A kernel built with `-DSELFTEST_TCP` runs the network service and its servers, an echo and a probe, in domains of their own on the hardware clock against a [scripted TCP peer](architecture/Networking.md#checks-of-tcp) that verifies every packet. The peer checks a cold start, a stream with losses, repeats and reordering, retransmission, a closed window, refused connections and the end of a stream. Through a probe server it checks reads and writes that run out of time, a port whose server never accepts, a server that breaks the rules and one that fails and starts again. The driver faults with a connection open, and the next life resets it and takes a new one. A second boot of the same kernel has the host's own sockets exchange long streams with the service through QEMU's user network, one of them without reading. | A missing, wrong or early segment, a lost byte, a stream cut short, an incorrect resource balance or an unexpected exception. |
| `test-short-replies` | A kernel built with `-DSELFTEST_SHORT_REPLIES`, whose virtio port tells each domain its device wrote a byte less than it did. Each driver reads only what its device says it wrote (virtio 1.3, 2.7.8.2): the entropy domain finds its page filled short, the disk trusts neither the status of its own read past the end nor that of the scribe's read, and the display, whose screen's information is long enough, finds the response to `RESOURCE_CREATE_2D` short of a header and ends. The boot must pass, with every page, buffer and line back. | A hang, an outcome other than `pass`, or a missing line. |
| `test-boot-max` | The same boot on QEMU's `max` CPU: the boot stub suits a CPU with more address bits and features. | As `test-boot`. |
| `test-panic` | A kernel built to panic is recognized: three ticks, then the reason `deliberate panic for the boot test`, then the power-off. | Another outcome or reason. |
| `test-hang` | A kernel built to halt is recognized as a hang after its banner, with no marker, no panic and no exception. | Any of those seen. |
| `test-trap` | A failed run-time check prints its panic line with the trap's syndrome, at the Swift line that failed. | Another line, syndrome or source line. |
| `test-wake-latency` | [Task wake latency](#task-wake-latency) on one and two cores, idle and with VirtIO interrupts. | Early wake, missing samples, wrong workload, retained resources or failed boot checks. |
| `test-fault`, `test-fault-null`, `test-fault-write`, `test-fault-execute`, `test-fault-overflow` | Each fault the kernel's mappings make (a read of the closed upper half, a read near address zero, a write to code, a branch to data, a push below the boot stack) prints its panic line with the reason, address and syndrome `Tests/Boot/check-fault.sh` names, and the core QEMU's log says took the fault (a thread runs on any core), takes that one exception and powers off. | `check-fault.sh` names the field that differs. |
| `test-core-fault` | A read near address zero on the second core, as soon as it enables interrupts, is reported from that core's own fault stack: the panic line names core 1, the boot core stops before it prints (no `CORES_NOT_STOPPED_LINE`), and that core takes the exception and powers off. | As the fault tests. |
| `test-thread-overflow` | Recursion on a thread's stack faults in the guard of the first free slot after one idle thread per core and the executor. The expected slot is `QEMU_CORES + 1` (3 with two cores). | As the fault tests. |
| `test-domain-kernel-trap` | A failed check in kernel code running on a typed domain's thread stops the kernel and does not end the domain (rule 19). | The domain ends instead, or another panic. |
| `test-task-switch` | `Scheduler.yield()` from a task panics with `a task cannot block or switch its thread`, in `Scheduler.swift`, before anything changed. | Another outcome or place. |
| `test-stack-starvation` | At 128 MiB, typed domains without a stack for the thread, its own code or its supervisor end `not started` and return their grants. At 640 MiB, `test-launch-slots` fills all 32,768 slots, checks a refused foreground launch and runs the same program after returning one slot. A refused launch of a file in a page buffer must give the pages back before the caller hears of it ([the breakage](../Tests/Breakages/staged-image-outlives-a-refusal.txt)). | A retained writer, stack, frame, page buffer or address space identifier, an incorrect ending, or a peer that stops running. |
| `test-console-writers` | Two threads wait on a full console channel. A single drain must let both finish without a line feed. In a separate round a stop must reach the second writer before the reader runs. Then a box with a console asks for `version`, which this direct kernel does not carry: it must end `not started: not in this image`, its writer closed, with the kernel's page frames, heap, thread stacks, slots and box identifiers as before, and `first` must then run to `exited with 0` (`Tests/Guest/Boot/AbsentProgramDemonstration.swift`). | The observer had to release a stranded writer, the stop missed its writer, a refusal that kept something or did not happen, a timeout or an unexpected exception. |
| `test-swift-apps` | Swift programs print what they should and fail when they cannot. `Tests/Programs/swift-output-test.c` runs the runtime's own `output.swift` on macOS, each case in a new process: the length of every request around a line feed and the buffer's end, writes taken in parts, three kinds of failed write and a reader that is gone. `swift-input-test.c` does the same for `input.swift`: how reads become lines, the end of the input and each refusal. `check-swift-programs.py` checks the linked image of each Swift program the `swift-apps` profile carries: one entry, nothing undefined, the buffer in writable memory, and an allocator and the code of `ProcessInfo` only in the programs that use them. A kernel built with `-DSELFTEST_SWIFT_APPS` then compares every byte `version`, `printer` and `longline` write, runs each without a console, and stops one that waits for room. It does the same with the programs that allocate: `statistics`, `objects`, whose 2000 objects take several budgets, and `copies`. `exhaustion` must be refused memory once and end at a breakpoint, `doublefree` at an undefined instruction, and `copies` is stopped with blocks in use. `statistics` then runs again. `identity` prints what `ProcessInfo` says of the system: the boot log carries its lines, and the boot test compares the name and version with `SystemIdentity.swift`, read apart by `sed`, and requires that versions compare as they should and that the instance is shared. All of it runs twice (`Tests/Guest/Boot/ApplicationsDemonstration.swift`). One channel stays open across `version` and two runs of `printer`. This exposes a missing line feed after the banner and an extra one between the tails. `vector` checks the registers and the record its words come in, and `arguments` prints them. `taker` checks what the `read` call takes and refuses, at a page boundary too, and `reader` the runtime's input, diagnostics and exit, with an input, without one and stopped while it waits (`ArgumentsDemonstration.swift` and `InputDemonstration.swift`). `pipeend` plays both ends of a pipe at the calls themselves (`PipeDemonstration.swift`): what each end refuses, 64 KiB through a buffer of 1 KiB with every byte checked, and either box stopped or failing while the other waits, for bytes or for room. Each way to end runs 16 times a round. Then `count` reads the lines of `version` and of those 64 KiB through a pipe, and a Swift program that prints without end must exit with 141 once its reader is stopped. A writer stopped while it waits for room must add nothing when its reader then takes all the pipe holds ([the rest of its request written](../Tests/Breakages/pipe-writes-after-a-stop.txt)). A copy of `version` in a page buffer must print what the bundled one does; a copy one byte short of its last segment and one with a damaged header must be refused, and the pages of a copy must be back while its program still waits (`StagedImageDemonstration.swift`; [length ignored](../Tests/Breakages/staged-image-ignores-its-length.txt), [pages held](../Tests/Breakages/staged-image-waits-for-the-box.txt)). The times are printed and not judged. A delimiter after the refusal status makes the prefix check distinguish 1 from 10. | The case and what differed; an image's fault; a program with another status or other bytes; something not given back. |
| `test-domain-stops` | A typed domain may end at any of its kernel entries and waits, and leaves nothing behind (rules 17 to 20, 23 to 25). A kernel built with `-DSELFTEST_DOMAIN_STOPS` runs sweeps in place of the demonstrations (`Tests/Guest/Boot/DomainStops`): a sweep runs the same domains again and again and ends one of them as its first kernel entry ends, then its second, and so on until it finishes by itself; another does the same at each of its waits, when none of its tasks can run. After each round the page frames, heap bytes, thread stacks, slots and device lines are as before, and no task woke late. The filler and the checker, ping and pong, sleeper, whose clock must hold no wait after, and the entropy domain are stopped; the counter is faulted, and its next life must serve the client to the end; then it is asked to stop just before the fault, and no other life may start. The first life must end as planned, including the fault after a stop request. Last, a domain is stopped while it waits in a full console. The exception log holds exactly the faults the kernel counted. | The sweep, `round <n>: ` and what went wrong, then a panic; a hang; a missing line. |
| `test-memory` | With 256 MiB the kernel prints the larger memory range the device tree gives, and its page line. | The 128 MiB line, or another page line. |
| `test-heap-retention` | [Heap bursts](#kernel-heap-retention) and temporary buffer allocations balance against free frames. | Missing payload, invalid record, changed control or unaccounted resources. |
| `test-second-owner` | Claiming the console's node twice panics with `the device tree has no such device`. | Another outcome. |
| `test-other-controller` | On a machine with a GICv3 the kernel prints its memory line, then refuses the controller it has no driver for, with the same reason. | Another outcome. |
| `test-early-allocation`, `test-interrupt-allocation` | The heap's hooks refuse an allocation before the heap exists and one in an interrupt (rule 4). | Another outcome or reason. |
| `test-exception-migration` | During the display demonstration, a domain allocation samples a peer core handling an IRQ. The scheduler resumes the job on that core before the heap finishes checking the snapshot. `Tests/Guest/Boot/ExceptionMigration.swift` observes the actual switch and the boot must finish. | No matching migration, a missing line, a panic, a timeout or an unexpected exception. |
| `test-boot-stub-exclusives` | `_start` and `arch_core_start`, the only code that runs with translation off, hold no exclusive access and no atomic memory instruction, and the rest of the image holds some, so the pattern still matches. Nothing is booted. | The offending instruction's line. |
| `test-exception-paths` | The kernel's call graph from the vector table's two routines reaches neither the heap's hooks (`posix_memalign`, `free`), nor the scheduler, nor the executor, nor a call through a register (`Tests/Build/exception-paths.sh`). Nothing is booted. | The chain of calls that reached one. |

### Boot outcomes

[boot-test.sh](../Tests/Boot/boot-test.sh) runs the direct profile under a deadline
and checks the serial stream as bytes. Invalid UTF-8 cannot hide a panic.

| Result | Meaning |
| --- | --- |
| `pass` | QEMU exits successfully, a line matches `someOS: BOOT PASS` and the panic prefix is absent. |
| `panic` | The serial stream contains `someOS: PANIC: `, even within another line. |
| `hang` | The timeout stops QEMU. |
| `qemu-error` | QEMU exits with a failure status. |
| `no-marker` | QEMU exits normally without a pass marker or panic prefix. |

A test expecting a specific failure also checks its cause. The deliberate hang must
print the banner without taking an exception. `check-fault.sh` compares the PC and
syndrome against QEMU and resolves the trap or faulting instruction in the image.
The deliberate load uses an invalid stack pointer to exercise the fault stack.

`check-exception-log.sh` checks the final power-off call and matches the allowed
exceptions for each profile. `--interrupts` accounts for EL1 timer interrupts and
returns. `--cores` permits secondary startup and an in-flight secondary interrupt
at shutdown. `--boxes` requires an EL0 supervisor call and accounts for EL0
exceptions and returns separately. `--domain-faults` sets the expected count of
contained EL1 breakpoints and data aborts. `--preemption-point` accounts for the
extra return through `arch_preempted` when a preempted job resumes.
`make test-harness` checks these classifications with a simulated QEMU process.

### Direct boot checks

`test-boot` follows the guest from early initialization to `someOS: BOOT PASS`.

- **Initialization.** The harness seeds both ends of `.bss` with nonzero words and
  checks that startup clears them. Serial output covers translation, physical pages,
  heap initialization, timers, threads and Swift tasks.
- **Concurrency.** Both cores must tick. Two typed domains and two EL0 programs run
  concurrently. A newly runnable thread must run on the signaled core before its next tick.
  The four-core variant (`test-boot-smp4`) exercises the same rule with three idle peers.
  If all three attempts fail, the serial log counts attempts with peers unready, a different
  core running the thread or the target's timer advancing. `IdleWakeProbeTests` checks timer
  selection with independent ticks. The `wake-on-unrelated-tick` and `wake-without-signal`
  breakages exercise the selection rule and the actual wake signal.
  The tests exercise channels, contained faults, supervision and stop requests.
- **Deadlines.** Kernel tasks wait on a clock whose time the test sets, so each deadline comes when
  it is told to. They check that a message wins over a deadline that comes with it, that no wait ends
  a nanosecond early, and that the clock keeps no entry of a wait that ended. A domain then waits on
  the system counter. Its first life faults during a wait and its second uses the same clock
  (`Tests/Guest/Boot/Timing/DeadlineDemonstration.swift`). Lateness has no upper bound here.
- **Drivers.** The PL031 interrupt wakes the clock driver across two lifetimes. Two
  domains exchange a page buffer 100 times. The entropy driver faults while the device
  holds a page. After reset the next driver receives its full allowance and completes
  three two-segment requests through interrupts.
- **Device traffic.** `Tests/Boot/check-virtio.sh` checks feature negotiation before
  each of six queue setups, descriptor chains, disk flushes, 246 GPU commands and two
  attachments. The compositor continues after the display driver faults at frame 40
  of 120. The restarted driver completes the sequence.
- **Storage.** A supervised service recovers from an interrupted commit. The trace
  includes initialization, the interrupted commit and four later commits, with flushes
  before and after the two superblock copies. The author can write and the reader has
  read-only access. On a disk from `Tools/disk-image.py`, the first MiB contains the host's 64 KiB
  at offset zero, the
  scribe's 64 KiB at 512 KiB and zeros elsewhere. `Tests/Boot/check-store.py`
  validates the store beyond that region.
- **Exceptions.** The log must account for timer interrupts and returns, allowing one
  in-flight interrupt on the secondary core at shutdown. It also checks secondary
  startup (`--cores`), EL0 exceptions (`--boxes`), contained faults (`--domain-faults`)
  and preemption returns (`--preemption-point`). The expected fault count is
  `STORE_DOMAIN_CPU_FAULTS` on a fresh disk or `DOMAIN_CPU_FAULTS` on the null disk,
  where the storage commit is skipped.

### Task wake latency

`make test-wake-latency` boots the same empty self-test kernel four times. Each
core count (one or two) runs once idle and once with a single typed driver.
[WakeLoad](../Tests/Guest/Domains/WakeLoad/WakeLoad.swift) repeatedly submits
one 4096-byte page to the VirtIO entropy device and checks the completion length.
QEMU permits 4096 bytes per 10 ms. In each block of ten consecutive pairs,
the guest must serve at least one device interrupt under load and none at idle.
Stopping the driver must reset the device and return the page.

[WakeLatency](../Tests/Guest/Boot/Timing/WakeLatency.swift) alternates 5 and 15 ms
requests to `Task.sleep(for:)`, discards four warm-up pairs and keeps 100 pairs.
It reads the guest counter immediately around the call, including submission and
executor delay. Only after the last wake does it print the requested duration,
start and resume counts, boot-core ticks and device interrupts per sample.
See `build/boot-test/wake-latency/<trial>-<cores>-<load>/serial.log`.

[The checker](../Tests/Boot/wake-latency.py) rounds each requested interval up to
whole counter units and subtracts the resulting deadline from the resume count.
It rejects early wakes. For each duration per boot it reports nearest-rank p50,
p95, p99 and maximum lateness in milliseconds, the number strictly late and the
number more than one extra tick late (10 ms at 100 Hz). Long delays are observations.
Each boot must still pass the exception checks and power off within 30 seconds.
`make test-wake-latency WAKE_SERIES=full` runs three rounds, reports every boot
and gives each metric's range across rounds. Host elapsed time does not enter
the calculation. Single-threaded TCG, its virtual clock and the host's scheduling
can all influence the measurements.

## Graphics

`make test-host FILTER=SomeGraphicsTests` checks the same Swift sources on
macOS using ordinary byte arrays. It covers transforms, stack and path limits,
row padding, source-over, masks, gradients and replay. The repeated draw test
measures retained array capacity after warm-up, excluding the destination.
`make test-hosted-seam` checks compilation against the machine stub.

`make test-host FILTER=WindowTests` checks resize replies, capture, departure,
spring reversal and overlap. `make test-desktop` drives the
[direct desktop](architecture/Graphics.md#desktop) over [QMP](../Tests/Boot/check-desktop.py).
One boot bypasses the launcher and verifies safe refusal of 4096×768 by the driver.
Five boots check 1280×720, 1024×768, 1920×1080, 3840×2160 and 1001×701, including a
partial final page. Each verifies the summary pixels, tablet endpoint,
maximization, restoration and shutdown. The default mode also replaces Display
with a maximized terminal. The captures are in `build/desktop/<mode>/about.png`.
`make test-host FILTER=DesktopTests` checks mode bounds, input reset and padding.
The 640×480 boot reads the version banner from the terminal pixels, saves
`build/desktop/session/desktop.png`, moves System over Terminal, resizes and
maximizes it, interrupts a minimize and restores a fully minimized window.
F8 in this test profile blocks the inspector with a page outstanding.
After closing it the terminal must run the same program again. F6 replaces
Display. Every scanout byte must match after recovery. The exception log
requires serialized foreground execution and the serial log confirms cleanup.

`make test-pointer` uses [QMP](../Tests/Boot/check-pointer.py) to inject hardware events.
The mouse and tablet appear on opposite sides of the keyboard in discovery order.
The mouse boot checks cursor pixels, pauses on a moving card before dragging
and holds a physical key across a focus change. The tablet driver faults during capture and must resume on a fresh grant. Escape
removes its client during a second drag. The remaining client receives the next
click. The keyboard-only boot exercises the same private channels without a pointer.
Each boot checks exception counts and the return of pages, slots and ports.

`make test-layers` first runs [LayerViewer](../Tools/LayerViewer/) without a window.
It compares each incremental frame with a fresh full render. Then the
[boot harness](../Tests/Boot/check-layers.py) compares the guest's six BGRX
checksums and work counters with those frames. It allows exactly one deliberate
display fault. During the one-second idle hold it captures the moved pair via
QEMU's monitor and compares all RGB bytes. The capture is saved in
`build/graphics/layers.png` and the guest logs in `build/graphics/layers/`.

The second boot uses `graphics=motion` and logs to `build/graphics/motion/`.
A barrier before the first move must be refused. Both moving cards must reach the same final pixels as their static counterparts.
The [timing check](../Tests/Boot/motion-metrics.py) compares the number of transfers
with the frame log, checks timestamp ordering and rejects drift or queued past slots.
It reports p50/p95/p99 wake lateness, preparation time and age from sampling to the
observed endpoint, plus missed deadlines, skipped slots and frames per second between
the first and last completion. The guest endpoint is fence return. The hosted probe
in `build/graphics/timing.txt` ends at CPU readiness. The 16.67 and 8.33 ms budgets
are measurement targets. A machine without a working display link reports only the
software runs. The [motion tests](../Tests/LibraryTests/SomeGraphics/MotionTests.swift)
compare three damping regimes with system math and sample a common trajectory at
30, 60, 90 and 120 Hz with gaps. They exercise retargeting, capture, release, limits,
reduced motion, grants and large stalls.

The first client must recover both a short upload and a refused foreign transaction,
then receive a replaced frame before the first presentation. Each producer rasterizes once
and zeros its returned pages. The new display must show the same full frame before any
partial update. Closing the front client with a pending upload exposes the back client,
which moves again. No additional pass may occur in the idle interval.

`make test-graphics` runs the [focused profile](architecture/Graphics.md) on
QEMU with the normal direct machine flags, null disk, two CPUs and 128 MiB.
[The harness](../Tests/Boot/check-graphics.py) checks boot outcomes and exception
logs, then compares a monitor screendump against an
[independent reference](../Tests/Boot/graphics-reference.py). The display
acknowledges both frames before capture. The old marker at (580,36) must be
paper and the final one at (600,36) teal. The reference reads the original
BDF rows and checks the chord error from the cubic polynomial's endpoint derivatives in double precision. Only partially covered
reference pixels on the cubic silhouette and chevrons allow channel differences
of at most 32 and 16 respectively. All other pixels must match exactly.
The verified screenshot is saved as `build/graphics/screen.png`.

The remaining boots grant one page too few, offer an unsupported 800×600 mode,
close the channels while holding frame one and omit the GPU. Each requires a
distinct diagnostic and forbids a successful presentation. With a GPU, the
kernel checks joined participants, reservation count, quotas, slots, buffer pages,
interrupt lines and port reset. Serial timings in counter units separate recording,
drawing and the send-to-return interval including copying, transfer and flush.
Divide by the reported counter frequency for seconds. No frame rate is required.

## Disk tests

The regular storage targets use [focused direct boots](architecture/Boot.md#focused-storage-boots).
Each guest must start the cores, probe the disk, release its resources and power off.
The exception checker uses the preemption address from the kernel under test. It rejects
EL0 activity and requires exactly the expected number of contained faults on each boot.
The full driver and queue-order checks remain in `test-boot`.

The following targets pass `test=disk` and keep the disk client selected by the kernel.
Each numbered boot starts a fresh guest. Persistence tests reuse the same disk image.

| Target | Boots | Scribe before storage | Expected storage faults per boot |
| --- | ---: | --- | ---: |
| `test-store` | 3 | Yes | 1 |
| `test-large-disk` | 2 | Yes | 1 |
| `test-storage-pieces` | 5 | Yes | 1 |
| `test-storage-faults` | 1 | Yes | 4 |
| `test-storage-recovery` | 1 | Yes | 1 |
| `test-storage-limits` | 1 | No | 0 |
| `test-storage-space` | 1 | No | 3 |
| `test-large-values` | 1 | No | 3 |
| `test-storage-replay` | 1 | No | 4 |

The scribe reads and writes 64 KiB in the first MiB. The disk driver then resets the
device before storage takes over. The whole-disk clients and trace replayer run alone.
The separate long `test-storage-boots` exercise keeps the full `make run` path.

### Storage-only boots

`make test-unfit-disks` passes `test=storage` to skip the scribe on every boot.
It starts eleven fresh guests. The harness first checks that `disk-image.py keep` preserves an
existing disk of a different size and one published during preparation. The guests then cover

- a null disk, a read-only disk, one without durable flush and one too small for a store
- a new writable store, including the deliberate first-commit interruption and recovery
- six copies with an old or future format, conflicting superblocks, an enlarged disk,
  a damaged provisioning mark or a mark for a different extent.

On refusal the host checks the reason and the outcomes of both clients. The disk driver
always probes its status with a read. [The trace check](../Tests/Boot/unfit-disk.py)
requires that read on the only active queue and permits only reads and flushes afterwards.
This catches even writes of identical bytes. All nine file-backed refusal cases also compare
the entire disk, including the first MiB. The null disk has only the trace check.
The valid store is checked independently by `check-store.py author`.

Only the valid store permits one deliberate domain fault. The ten refused disks must
finish without any. `make test-harness` includes the trace and image checker's negative
cases without starting a guest.

## Outside `make test`

| Extended storage tests | Coverage | Failure conditions |
| --- | --- | --- |
| `test-storage-trace` | Whatever comes after whatever, the store keeps what it answered. Not part of `make test`: it takes about a minute. The store's library does 100,000 random steps, 2,500 for each of 40 seeds, on a simulated disk: documents and large values written, linked, renamed and removed in four sessions, commits, older revisions opened and gone back to, room made, scrubs, and the collector stopped at any moment, also beside a scrub. Between them the power goes, also in the middle of a step, with each unflushed write lost, kept or torn; the disk refuses a request; one copy of something goes bad; and on a copy of the disk something is destroyed for good. After each step the answer is held against a model (`Libraries/StoreTrace`) that knows nothing of disks. `SEEDS=41-440` does other traces, a million steps in about eight minutes. A trace that goes wrong is shortened to the fewest steps that still do, and left in `build/storage-trace/trace-<seed>.txt`, which `TRACE=<file>` does again. | The seed, the step, what was wrong, and the file with the shortened trace. |
| `test-storage-boots` | What `make run` keeps never fills up. Not part of `make test`: it takes about half an hour. The normal kernel boots `STORAGE_BOOT_COUNT` times, 300, on one image of 4 MiB, each a boot that must pass; then `Tests/Boot/check-store.py old-author` requires 900 commits, fewer revisions than that, and each of those whole. | A boot that fails, or a commit too few. |

- **`make lint`:** the formatter, `Tests/Lint/source-checks.sh` (layering, who may say `unsafe`,
  single owners, banned words, file length, [Swift first](INVARIANTS.md#swift-first))
  and `Tests/Lint/boot-strings.sh`, which checks that the
  strings the kernel prints and the tests expect agree. It also rejects a hard-coded system
  prefix in diagnostics or their expectations. To exercise a display name change, edit only
  `SystemIdentity.name` in a scratch copy and run `make test-quick test-panic test-fault test-uefi-kernel`.
  The language check lists individual exceptions for C and C++ source files in
  the kernel, system profiles, EFI loader, domains, protocols, libraries and bundled programs.
  System files follow the Core rules and cannot invoke `Machine` directly.
  Reviewers check assembly, headers and the reason for each exception.
- **`make test-build-system`:** checks the build in a scratch copy of the tree: an up-to-date tree
  builds nothing; a deleted, added or restored source and a changed flag rebuild; a deleted
  concurrency module rebuilds the runtime; an edit to a box's program reaches the bundle and the
  link; a change to the Swift programs' runtime relinks those programs alone; the module registry
  refuses a name registered twice, a domain folder with no source and one it does not register;
  `clean` refuses unsafe paths. Run `make test-build-system CHECKS=composition` to
  isolate the profile switches. The same build folder goes from direct to guarded EFI,
  then product EFI and back to direct. Each step checks the recorded sources, flags,
  search paths and linked programs. The full build checks include these switches.

## Regression checks with deliberate breakages

A test that passes says little until it has been seen to fail. `make test-breakages` breaks a copy of the
tree in `build/breakages`, in one place at a time, and requires that a test notices. Each file of
`Tests/Breakages/` is one breakage: what would go wrong, the lines it changes, what builds them, the test
that must fail, and a text that only this failure prints. `Tools/check-breakages.py` says how to write one,
and how each may end:

- **caught:** the test failed for that reason. Every breakage must end so.
- **survived:** the test passed. Either it needs a scenario, or the breakage does no harm: another part
  of the code already does the same, or what it breaks cannot be reached. Find out which before writing a
  test, and do not keep a harmless one.
- **wrong sign:** the test failed for another reason, or the runner had to stop `make` after its time
  limit, even if the sign had appeared. A boot's own timeout can still be the failure the test expects.
- **stale:** the source is missing from the current tree or the old lines do not occur exactly once.
  Files left in the copy by a build cannot be sources.
- **not built:** the broken copy did not build.

The intact copy must pass first. A breakage of `Support` or of a library names a host test, with
`FILTER=`, and takes some 15 seconds; one that needs a kernel takes about 30, and more when it hangs the
boot. `ONLY=<name>` tries one, and `build/breakages/logs` keeps what each step printed.
Use the focused merge selection above. The nightly run checks every case separately from `make test`.

The selection tests must catch [an unrecognized path losing coverage](../Tests/Breakages/test-plan-drops-unknown-paths.txt),
[an untracked file being omitted](../Tests/Breakages/test-plan-ignores-new-files.txt)
and [a conflicted index being accepted](../Tests/Breakages/test-plan-accepts-conflicts.txt).

Of the pipes `test-swift-apps` must catch [a writer left waiting without a reader](../Tests/Breakages/pipe-strands-the-writer.txt),
[a reader left waiting without a writer](../Tests/Breakages/pipe-strands-the-reader.txt),
[a stop that misses a full pipe](../Tests/Breakages/stop-misses-a-full-pipe.txt) and
[a cut write that looks whole](../Tests/Breakages/pipe-hides-a-cut-write.txt).

Of a lost reader it must catch [a program that goes on](../Tests/Breakages/swift-output-ignores-a-lost-reader.txt)
and [the rest of a short write lost](../Tests/Breakages/swift-output-drops-a-short-write.txt), and of the input
[a line lost between two reads](../Tests/Breakages/swift-input-loses-a-split-line.txt).

`test-swift-apps` must catch [a tail lost at exit](../Tests/Breakages/swift-output-loses-its-tail.txt),
[a refusal forgotten before the exit](../Tests/Breakages/swift-output-forgets-a-refusal.txt) and
[lines held until the buffer is full](../Tests/Breakages/swift-output-holds-its-lines.txt), whose text
arrives complete and differs only in its requests. Of the programs' heap it must catch
[memory that never comes back](../Tests/Breakages/application-heap-keeps-what-is-freed.txt) and
[a double `free` let through](../Tests/Breakages/application-heap-ignores-a-bad-free.txt). `BoxHeapTests`
must catch [new pages asked for in place of the free end](../Tests/Breakages/application-heap-wastes-its-free-end.txt)
and [a bad alignment served](../Tests/Breakages/application-heap-serves-a-bad-alignment.txt).

### What the breakages show

One row for each [rule](INVARIANTS.md) about ownership, stopping, restart and return. A cell names the test that
notices when the rule is broken there, and links to the breakage that proved it. *Untested* means that no breakage
has shown a test to notice, though some test may run that code; a dash means that it cannot happen, or that another
row covers it. A breakage that comes, goes or finds another test changes its cell.

| Rule | Normal work | Error | Stop or cancellation | Several at once | Restart |
| --- | --- | --- | --- | --- | --- |
| 6, one owner | [`PageFrameAllocatorTests`](../Tests/Breakages/page-frames-given-to-two.txt) | [`test-fixture`](../Tests/Breakages/page-frames-may-go-back-twice.txt) | [`test-domain-stops`](../Tests/Breakages/domain-end-keeps-its-arena.txt) | — | — |
| 9, a hang fails | [`test-harness`](../Tests/Breakages/boot-without-its-marker-passes.txt) | [`test-harness`](../Tests/Breakages/panic-after-the-marker-passes.txt) | [`test-harness`](../Tests/Breakages/boot-that-hangs-passes.txt) | — | — |
| 17, a domain's arena | [`test-boot`](../Tests/Breakages/domain-allocates-from-the-kernels-heap.txt) | — | [`test-boot`](../Tests/Breakages/domain-end-keeps-its-waiters.txt), [`test-boot`](../Tests/Breakages/domain-end-keeps-its-deadlines.txt), [`test-domain-stops`](../Tests/Breakages/domain-end-keeps-its-waiting-senders.txt) | [`test-boot`](../Tests/Breakages/job-goes-to-the-domain-that-runs.txt) | *untested* |
| 18, who holds a right | [`SlotTableTests`](../Tests/Breakages/slot-answers-any-holder.txt) | [`SlotTableTests`](../Tests/Breakages/slot-name-finds-the-next-slot.txt), [`test-boot`](../Tests/Breakages/slot-is-charged-to-nobody.txt), [`test-boot`](../Tests/Breakages/domain-gets-the-standard-slot-limit.txt) | [`test-domain-stops`](../Tests/Breakages/received-buffer-stays-the-kernels.txt) | *untested* | [`test-net`](../Tests/Breakages/next-life-gets-the-standard-slot-limit.txt) |
| 19, a domain's fault | — | [`test-boot`](../Tests/Breakages/domain-fault-stays-an-exception.txt), [`test-domain-kernel-trap`](../Tests/Breakages/kernel-fault-ends-a-domain.txt) | — | *untested* | — |
| 20, preemption and restart | [`test-boot`](../Tests/Breakages/tick-preempts-nobody.txt) | [`SupervisionStateTests`](../Tests/Breakages/supervisor-never-gives-up.txt) | [`test-domain-stops`](../Tests/Breakages/preempted-domain-goes-on-past-its-stop.txt), [`test-domain-stops`](../Tests/Breakages/stop-misses-a-full-console.txt), [`test-domain-stops`](../Tests/Breakages/supervisor-restarts-past-a-stop.txt), [`test-domain-stops`](../Tests/Breakages/stop-sweep-misses-the-fault.txt), [`SupervisionStateTests`](../Tests/Breakages/supervision-forgets-a-stop.txt) | [`ConsoleChannelStateTests`](../Tests/Breakages/console-stop-reaches-one-writer.txt) | [`test-domain-stops`](../Tests/Breakages/domain-end-closes-lent-slots.txt), [`SupervisionStateTests`](../Tests/Breakages/finished-domain-lives-again.txt) |
| 22, the kernel lock | [`test-boot`](../Tests/Breakages/kernel-code-runs-without-the-lock.txt) | [`test-core-fault`](../Tests/Breakages/panic-leaves-the-other-cores.txt) | [`test-domain-stops`](../Tests/Breakages/stopped-code-keeps-the-kernel-lock.txt) | [`SpinLockTests`](../Tests/Breakages/spin-lock-lets-two-in.txt) | — |
| 23, a device's interrupt | [`DeviceLineStateTests`](../Tests/Breakages/device-line-misses-an-early-interrupt.txt) | — | [`test-domain-stops`](../Tests/Breakages/domain-end-keeps-its-device-waiters.txt) | [`DeviceLineStateTests`](../Tests/Breakages/device-line-wakes-one-task.txt) | [`DeviceLineStateTests`](../Tests/Breakages/device-line-keeps-an-interrupt-over-its-close.txt) |
| 24, what a device reaches | [`test-domain-stops`](../Tests/Breakages/returned-buffer-stays-the-kernels.txt) | [`ChainLayoutTests`](../Tests/Breakages/device-writes-past-a-buffer.txt) | [`test-domain-stops`](../Tests/Breakages/device-reset-keeps-its-buffers.txt), [`test-boot`](../Tests/Breakages/attached-buffer-goes-back-before-the-reset.txt) | *untested* | — |
| 25, a driver's next life | — | — | [`test-domain-stops`](../Tests/Breakages/device-is-not-reset.txt) | — | [`test-domain-stops`](../Tests/Breakages/driver-goes-on-with-old-rings.txt) |
| 26, durable objects only | [`StoreEngineTests`](../Tests/Breakages/map-overwrites-the-publication-before.txt) | [`EngineRecoveryTests`](../Tests/Breakages/engine-goes-on-past-a-failed-publication.txt) | *untested* | — | [`EngineRecoveryTests`](../Tests/Breakages/publication-before-its-objects.txt), [`EngineRecoveryTests`](../Tests/Breakages/commit-answered-before-it-is-durable.txt), [`EngineRecoveryTests`](../Tests/Breakages/store-shows-what-is-not-durable.txt) |
| 27, formatting | [`OpeningOfDamagedStoresTests`](../Tests/Breakages/store-clears-its-mark-unchecked.txt) | [`StoreProvisionTests`](../Tests/Breakages/format-takes-an-unmarked-disk.txt), [`OpeningOfDamagedStoresTests`](../Tests/Breakages/store-repairs-before-it-refuses.txt), [`OpeningCutShortTests`](../Tests/Breakages/store-is-made-with-one-copy.txt) | — | — | [`OpeningOfDamagedStoresTests`](../Tests/Breakages/store-finishes-a-format-unchecked.txt), [`OpeningCutShortTests`](../Tests/Breakages/store-trusts-a-lost-repair.txt), [`OpeningCutShortTests`](../Tests/Breakages/format-skips-an-unreadable-parent.txt) |
| 30, reachable blocks | [`ReclaimTests`](../Tests/Breakages/collector-forgets-the-state-before.txt), [`ReclaimRecoveryTests`](../Tests/Breakages/freed-blocks-taken-before-they-are-durable.txt) | [`ReclaimRecoveryTests`](../Tests/Breakages/collector-walks-past-damage.txt) | [`TraceTests`](../Tests/Breakages/collector-stop-takes-a-scrubs-marks.txt) | [`ReclaimTests`](../Tests/Breakages/collector-misses-an-open-revision.txt), [`ReclaimInterleavingTests`](../Tests/Breakages/collector-misses-a-session-that-ended.txt), [`ReclaimInterleavingTests`](../Tests/Breakages/collector-frees-what-was-just-stored.txt) | — |
| 31, repair | [`ScrubTests`](../Tests/Breakages/scrub-writes-over-the-whole-copy.txt) | [`ScrubRecoveryTests`](../Tests/Breakages/scrub-takes-a-gone-disk-for-damage.txt), [`OpeningCutShortTests`](../Tests/Breakages/scrub-trusts-a-lost-repair.txt), [`ScrubRecoveryTests`](../Tests/Breakages/scrub-hides-a-map-it-passed-over.txt), [`ScrubRecoveryTests`](../Tests/Breakages/scrub-hides-a-comparison-it-passed-over.txt) | [`ScrubRecoveryTests`](../Tests/Breakages/scrub-stop-keeps-its-marks.txt) | [`ScrubRecoveryTests`](../Tests/Breakages/scrub-writes-over-a-clients-block.txt), [`ScrubRecoveryTests`](../Tests/Breakages/cycle-begins-beside-a-scrub.txt) | — |

## Kernel heap retention

`make test-heap-retention` boots the `empty` profile with `SELFTEST_HEAP_RETENTION` on two
cores. It samples `holes` at 128 MiB and `tail` at 40 MiB. For measurements run
`make test-heap-retention HEAP_SERIES=full`. This uses a single kernel ELF for three
rounds of nine fresh boots. Each round runs the following workloads in order at
128 MiB, then repeats just `empty`, `ipc` and `tail` at 40 MiB.

| Boot argument | Work in each of 18 cycles |
| --- | --- |
| `retention=empty` | Keep only the common fixture, a warmed channel and 64 empty array slots. |
| `retention=ipc` | Fill the channel with 64 integers, then drain it in FIFO order. |
| `retention=bulk` | Hold 64 independent 16 KiB arrays, then release them in reverse order. |
| `retention=holes` | Begin as in bulk, free alternating arrays, replace them with 24 KiB arrays, then release all. |
| `retention=large` | Hold and release one 8 MiB array. |
| `retention=tail` | Run one extra large burst as cycle 0 before the 18 IPC cycles. |

Read `build/boot-test/heap-retention/<round>-<MiB>-<mode>/serial.log`. Each
`retention` record gives the mode, cycle, phase, region count, heap capacity in bytes,
live block bytes, free frames, buffer frames, stacks, open slots and ASIDs in use.
`ready` and `end` bracket the lifetime of the fixture. Compare `base` with `before`,
`held`, the optional `gaps` and `refill`, and `idle` after release. These samples
capture operation boundaries. Shorter peaks between samples are invisible.

At baseline, after cycle 0 if present, and after cycles 1 and 18, the kernel
requests 2,025 and 8,100 contiguous pages in turn. Each successful request must
return all its pages before the next one. A refusal is recorded as a measurement.
Compare it with the matching control and check whether enough pages were free.
The 40 MiB configuration tests sensitivity to pressure and sets no product minimum.

The host prints the ELF digest, machine flags and a summary per boot. Each tuple
lists regions, capacity, live bytes and free frames. Growth lists the cycle and
bytes added. A plateau means all four idle values in cycles 3 through 18 equal
those of cycle 2. Unused bytes exclude 32 bytes per region and include free block
headers. Their sum gives no guarantee that a particular request fits or that
whole regions are free.

## The self-test kernels

The kernels that panic, halt, trap or fault on purpose are compile-time variants of the normal
one: `-DSELFTEST_PANIC`, `-DSELFTEST_HANG`, `-DSELFTEST_TRAP`, `-DSELFTEST_SECOND_OWNER`, and the
fault kernels `-DSELFTEST_FAULT`, `_FAULT_NULL`, `_FAULT_WRITE`, `_FAULT_EXECUTE` and
`_FAULT_OVERFLOW`, and `-DSELFTEST_CORE_FAULT`, each with `-DSELFTEST_DELIBERATE_FAULT` beside it, the console test `-DSELFTEST_CONSOLE_WRITERS` (`Tests/Guest/Boot/ConsoleWritersDemonstration.swift`),
the Swift programs' test `-DSELFTEST_SWIFT_APPS`,
the sweeps `-DSELFTEST_DOMAIN_STOPS` (`Tests/Guest/Boot/DomainStops`), and the kernels
that test the drivers and the storage domain, `-DSELFTEST_DISK_DEPARTURES`,
`-DSELFTEST_SHORT_REPLIES`, `-DSELFTEST_STORAGE_FAULTS`, `-DSELFTEST_STORAGE_LIMITS`,
`-DSELFTEST_STORAGE_SPACE`, `-DSELFTEST_LARGE_VALUES`, `-DSELFTEST_STORAGE_RECOVERY` and
`-DSELFTEST_STORAGE_REPLAY`. Each is built into
`build/selftest-<name>` by `selftest-kernel-<name>`, from the table `SELFTEST_KERNELS` and its
`SELFTEST_KERNEL_DEFINES_<name>` in the Makefile. `test-kernels` builds them all at once.
The focused storage boots also use `/chosen/bootargs` to select clients. The graphics
kernel recognizes `graphics=watch`, `graphics=quota` and `graphics=closed` for the
long hold, short allowance and early receiver exit respectively. The layer scene
uses `graphics=layers` for static frames, `graphics=motion` for timed motion and
`graphics=watch-layers` for the longer animated demonstration.

## Logs and manual boot tests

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
their queues in the order they first took one. The first entropy domain submits one page and faults,
as the serial and exception logs must show. The reset can beat the device to that page. If it took
the page, the trace must show a single written descriptor. The second life must complete all three
chains of two, each the page's two halves. The block device's chains are reads (header,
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
sh Tests/Boot/boot-test.sh --expect pass --timeout 30 build/kernel.elf <output dir>
```

The script's header lists its other options: `--expect-reason`, `--expect-line-start`
(repeatable), `--reject-line-start` (repeatable: no line may start so) and `--qemu-arg`
(repeatable, appended to QEMU's command line). A test that expects a panic requires a single
panic prefix at the start of the final line. It rejects `CORES_NOT_STOPPED_LINE`, the warning
printed when another core did not stop in time.
