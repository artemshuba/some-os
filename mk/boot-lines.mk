# What the boot tests expect: the lines each boot prints and the panics each self-test kernel gives,
# with the text the kernel's Swift constants hold (Tests/Lint/boot-strings.sh compares the two), the
# machines the tests vary and the values they read from an image. The boot tests' recipes in the root
# Makefile pass these to Tests/Boot/boot-test.sh.
#
# Included by the root Makefile at the end of its "Tests" section, after the machine's flags and
# SYSTEM_NAME, which the lines name, and before its targets. It holds variables and functions alone:
# no rule, so it never sets the default goal. Nothing is built from it; a change here changes what the
# boot tests require, not a kernel.

# The panic a task gives when its code switches its thread: the text of `taskSwitchesReason` in
# Kernel/Core/Threads/Scheduler.swift. test-task-switch requires it, raised in that file.
TASK_SWITCH_PANIC_REASON := a task cannot block or switch its thread
TASK_SWITCH_PANIC_LINE := $(SYSTEM_NAME): PANIC: $(TASK_SWITCH_PANIC_REASON) (Core/Scheduler.swift:

# The reason the deliberately panicking kernel gives: the text of its `panic` call in
# System/Profiles/Direct.swift. test-panic accepts this panic and no other.
SELFTEST_PANIC_REASON := deliberate panic for the boot test

# The start of the line every kernel prints once Swift runs, before its self-test variant ends it:
# `kernelMain` in Kernel/Core/Boot/KernelMain.swift. test-hang requires it, so a kernel that hangs
# before it reaches Swift does not pass for the deliberate halt.
BANNER_LINE_START := $(SYSTEM_NAME): running on

# The memory line the normal boot prints on the machine of QEMU_MACHINE_FLAGS, whose `-m 128M` gives
# 128 MiB of RAM from 0x4000_0000 (the device tree's `/memory@40000000` node, `reg` entry 0): the
# text of `memoryLineStart` in Kernel/Core/Boot/KernelMain.swift and the stretch. test-boot
# requires it.
BOOT_RAM_START := 0x0000000040000000
BOOT_RAM_END := 0x0000000048000000
BOOT_MEMORY_LINE := $(SYSTEM_NAME): memory $(BOOT_RAM_START)..<$(BOOT_RAM_END)

# The memory test's machine: the same flags with more RAM. A later `-m` replaces the earlier one.
LARGER_MEMORY := 256M

# The memory line the kernel must print on that machine, 256 MiB from the same start, read from
# the device tree and not assumed: the same text as BOOT_MEMORY_LINE with the larger stretch.
# test-memory requires it.
LARGER_RAM_END := 0x0000000050000000
LARGER_MEMORY_LINE := $(SYSTEM_NAME): memory $(BOOT_RAM_START)..<$(LARGER_RAM_END)

# The start of the page line, before its counts: the text of `pageLineStart` in
# Kernel/Core/Boot/KernelMain.swift.
PAGE_LINE_START := $(SYSTEM_NAME): page frames:

# The size of a page frame: the 4 KiB translation granule, PAGE_SIZE in
# Kernel/Arch/aarch64/Boot/kernel.ld.
PAGE_FRAME_BYTES := 4096

# page-line: the page line the image $(1) must print on a machine whose RAM runs from $(2) to $(3):
# every frame of that RAM, then the free ones, those above the image's end, `__kernel_end`, read
# from the image, less the bitmap's pages: one bit per frame, rounded up to whole pages.
page-line = $(PAGE_LINE_START) $(shell echo $$((($(3) - $(2)) / $(PAGE_FRAME_BYTES)))), free $(shell \
	echo $$((($(3) - $(call probe-address,$(1),__kernel_end)) / $(PAGE_FRAME_BYTES) - \
	(($(3) - $(2)) / $(PAGE_FRAME_BYTES) + 8 * $(PAGE_FRAME_BYTES) - 1) / (8 * $(PAGE_FRAME_BYTES)))))

# The reason the kernel built to claim its console twice panics with: the inventory refuses the
# second claim of the one console node, `DiscoveryError.noSuchDevice.reason` in
# Kernel/Drivers/Discovery/DiscoveryError.swift. test-second-owner accepts this panic and no other.
SECOND_OWNER_PANIC_REASON := the device tree has no such device

# How many timer interrupts a boot that gets past discovery takes before it ends: `ticksBeforeEnd` in
# Kernel/Core/Boot/BootTicks.swift, which waits for that many ticks. test-boot, test-panic and
# test-memory require at least this many IRQs in QEMU's log before the power-off.
TICK_INTERRUPTS := 3

# The start of the timer line the normal boot prints on the machine of QEMU_MACHINE_FLAGS: the text
# of `timerLineStart` in Kernel/Core/Boot/BootTicks.swift and the ID of the timer's interrupt, 27:
# entry 2 of the `/timer` node's `interrupts` is private peripheral interrupt 11 (`<1 11 0x304>`,
# observed in QEMU 11.1.4's device tree), and private peripheral interrupt n is ID 16 + n (Arm IHI
# 0048B.b, 2.2.1). test-boot requires it.
TIMER_LINE_START := $(SYSTEM_NAME): timer interrupt 27, counter at

# The line of the last tick the normal boot waits for: the text of `tickLineStart` and
# `ticksBeforeEnd` in Kernel/Core/Boot/BootTicks.swift. test-boot requires it.
LAST_TICK_LINE := $(SYSTEM_NAME): tick $(TICK_INTERRUPTS)

# The line the normal boot prints once every core of QEMU_MACHINE_FLAGS has started and ticked on
# its own timer: the text of `run(writingTo:)` in Kernel/Core/Boot/CoreStartup.swift. test-boot
# requires it.
CORES_LINE := $(SYSTEM_NAME): cpus: $(QEMU_CORES) started, each ticking on its own timer

# The two lines of the cores' demonstration, which the normal boot prints after the cores' line when
# more than one core runs: `spinnersLine` and `wakeLine` in Tests/Guest/Boot/CoresDemonstration.swift.
# test-boot requires both, and the twins' BOX_TWINS_AT_ONCE_LINE, with QEMU_CORES above 1.
CORES_AT_ONCE_LINE := $(SYSTEM_NAME): domains spinner and twin: ran their own code at once, on two cores
CORES_WAKE_LINE := $(SYSTEM_NAME): cores: a thread made ready while another core idled ran there before its next tick
cores-line-arguments = $(if $(filter-out 1,$(QEMU_CORES)),--expect-line-start '$(CORES_AT_ONCE_LINE)' \
	--expect-line-start '$(CORES_WAKE_LINE)' --expect-line-start '$(BOX_TWINS_AT_ONCE_LINE)')

# The line a panic prints before its own when another core did not stop in time:
# `coresNotStoppedLine` in Kernel/Core/Panic/Panic.swift. Every test that expects a panic rejects it,
# so a panic that stopped no other core fails.
CORES_NOT_STOPPED_LINE := $(SYSTEM_NAME): a core did not stop before the panic

# The four lines of the heap's demonstration, which the normal boot prints after its ticks: the text
# of `lineStart` and the lines' words in Tests/Guest/Boot/HeapDemonstration.swift. The first region
# is 64 pages, `pagesPerGrowth` in Kernel/Core/Memory/KernelHeap.swift. test-boot requires all four.
HEAP_REGION_LINE := $(SYSTEM_NAME): heap: 1 region of 262144 bytes
HEAP_COLLECTIONS_LINE := $(SYSTEM_NAME): heap: list sum 5050, array count 100, squares[12] = 144
HEAP_COPY_LINE := $(SYSTEM_NAME): heap: a changed copy left its original alone
HEAP_RETURNED_LINE := $(SYSTEM_NAME): heap: all memory of the demonstration was returned

# The six lines of the threads' demonstration, which the normal boot prints after the heap's: the
# text of `lineStart` and the lines' words in Tests/Guest/Boot/ThreadDemonstration.swift, whose two
# threads write three rounds each, taking turns, whose boot thread sleeps `sleepTicks`, 5, whose
# producer hands `roundCount`, 3, numbers to the consumer, and whose two threads check the
# callee-saved registers across switches. test-boot requires all six.
THREAD_ORDER_LINE := $(SYSTEM_NAME): threads: ping 1, pong 1, ping 2, pong 2, ping 3, pong 3
THREAD_END_LINE := $(SYSTEM_NAME): threads: both finished, stacks returned
THREAD_SLEEP_LINE := $(SYSTEM_NAME): threads: slept 5 ticks, woke at tick 5 or later
THREAD_EVENT_LINE := $(SYSTEM_NAME): threads: consumer took 1, 2, 3 from the producer
THREAD_JOIN_LINE := $(SYSTEM_NAME): threads: joined
THREAD_REGISTER_LINE := $(SYSTEM_NAME): threads: callee-saved registers survived the switch

# The lines of two writers on one full console channel (test-console-writers).
CONSOLE_DRAIN_LINE := $(SYSTEM_NAME): console: one drain woke both writers
CONSOLE_STOP_LINE := $(SYSTEM_NAME): console: stop reached the second writer

# The lines of a box whose program the console writers kernel does not carry, refused with nothing kept,
# and of one it carries, run after it (test-console-writers).
ABSENT_PROGRAM_LINE := $(SYSTEM_NAME): bundle: version not started: not in this image, and everything it took came back
PRESENT_PROGRAM_LINE := $(SYSTEM_NAME): bundle: first exited with 0 after the refusal

# The lines of one round of the Swift programs (test-swift-apps), $(1) its number: printing, refused at
# a line feed, at exit and at a full buffer, stopped while waiting for room, then printing again; with a
# heap: arrays, strings and objects, memory that runs out, a block given back twice, and a stop with
# blocks in use; and what `identity` printed of the system, compared with its source. Then the line of
# both rounds.
SWIFT_APPS_LINE := $(SYSTEM_NAME): apps:
SWIFT_APPS_WELL := exited with 0, every byte as expected
swift-apps-round-arguments = $(foreach program,version printer longline, \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): $(program) without a console: exited with 1.') \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): version: $(SWIFT_APPS_WELL)' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): printer, first: $(SWIFT_APPS_WELL)' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): printer, second: $(SWIFT_APPS_WELL)' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): longline: $(SWIFT_APPS_WELL)' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): longline, stopped while it waited: stopped by its parent, every byte as expected' \
	$(foreach program,statistics objects copies, \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): $(program): $(SWIFT_APPS_WELL)') \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): exhaustion: every byte as expected, refused memory: 1, stopped by a fault: breakpoint at' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): doublefree: every byte as expected, refused memory: 0, stopped by a fault: undefined instruction at' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): copies, stopped while it waited: stopped by its parent, every byte as expected' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): statistics, after the rest: $(SWIFT_APPS_WELL)' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): identity printed [$(SWIFT_VERSION_BANNER)]' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): identity printed [$(SWIFT_VERSION_NUMBERS)]' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): identity printed [checks: as expected]' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): identity: exited with 0' \
	--expect-line-start '$(SWIFT_APPS_LINE) round $(1): version, after the rest: $(SWIFT_APPS_WELL)'

# What the programs started with words say of them (ArgumentsDemonstration), in each round: `vector` ends
# with 0 when the record is right, and with 100 when it got no words; `arguments` prints each of its own.
SWIFT_WORDS_LINE := $(SYSTEM_NAME): arguments:
swift-words-arguments = \
	--expect-line-start '$(SWIFT_WORDS_LINE) vector: exited with 0.' \
	--expect-line-start '$(SWIFT_WORDS_LINE) vector without words: exited with 100.' \
	--expect-line-start '$(SWIFT_WORDS_LINE) words: 9' \
	--expect-line-start '$(SWIFT_WORDS_LINE) [arguments]' \
	--expect-line-start '$(SWIFT_WORDS_LINE) [Ada]' \
	--expect-line-start '$(SWIFT_WORDS_LINE) [Ada Lovelace]' \
	--expect-line-start '$(SWIFT_WORDS_LINE) []' \
	--expect-line-start '$(SWIFT_WORDS_LINE) ["]' \
	--expect-line-start '$(SWIFT_WORDS_LINE) [\]' \
	--expect-line-start '$(SWIFT_WORDS_LINE) [8]' \
	--expect-line-start '$(SWIFT_WORDS_LINE) words: 1' \
	--expect-line-start '$(SWIFT_WORDS_LINE) words: 0' \
	--expect-line-start '$(SWIFT_WORDS_LINE) again: the same' \
	--expect-line-start '$(SWIFT_WORDS_LINE) exited with 0.' \
	--reject-line-start '$(SWIFT_WORDS_LINE) again: others'

# What the programs of InputDemonstration make of their input, each line feed they write shown as `|`.
SWIFT_INPUT_LINE := $(SYSTEM_NAME): input:
swift-input-arguments = \
	--expect-line-start '$(SWIFT_INPUT_LINE) taker: exited with 0.' \
	--expect-line-start '$(SWIFT_INPUT_LINE) echo, before the next step: [[Ada Lovelace]|]' \
	--expect-line-start '$(SWIFT_INPUT_LINE) echo, before the next step: [[]|]' \
	--expect-line-start '$(SWIFT_INPUT_LINE) echo: [[tail]|ended|]' \
	--expect-line-start '$(SWIFT_INPUT_LINE) echo: exited with 0.' \
	--expect-line-start '$(SWIFT_INPUT_LINE) typed, before the next step: [line of 5|]' \
	--expect-line-start '$(SWIFT_INPUT_LINE) typed, before the next step: [discarded|]' \
	--expect-line-start '$(SWIFT_INPUT_LINE) typed, before the next step: [line of 1|]' \
	--expect-line-start '$(SWIFT_INPUT_LINE) typed: [ended|]' \
	--expect-line-start '$(SWIFT_INPUT_LINE) typed: exited with 0.' \
	--expect-line-start '$(SWIFT_INPUT_LINE) prompt, before the next step: [Name: ]' \
	--expect-line-start '$(SWIFT_INPUT_LINE) prompt: [hello Ada|]' \
	--expect-line-start '$(SWIFT_INPUT_LINE) prompt: exited with 0.' \
	--expect-line-start '$(SWIFT_INPUT_LINE) diagnose: [half a line]' \
	--expect-line-start '$(SWIFT_INPUT_LINE) diagnose, diagnostics: [usage: reader|]' \
	--expect-line-start '$(SWIFT_INPUT_LINE) diagnose: exited with 2.' \
	--expect-line-start '$(SWIFT_INPUT_LINE) discard: [ended|]' \
	--expect-line-start '$(SWIFT_INPUT_LINE) discard: exited with 1.' \
	--expect-line-start '$(SWIFT_INPUT_LINE) stop, before the next step: [[one]|]' \
	--expect-line-start '$(SWIFT_INPUT_LINE) stop: stopped by its parent.' \
	--expect-line-start '$(SWIFT_INPUT_LINE) count: [3|]' \
	--expect-line-start '$(SWIFT_INPUT_LINE) count: exited with 0.' \
	--expect-line-start '$(SWIFT_INPUT_LINE) count of nothing: [0|]' \
	--expect-line-start '$(SWIFT_INPUT_LINE) count of nothing: exited with 0.' \
	--expect-line-start '$(SWIFT_INPUT_LINE) count with a lost line: exited with 1.' \
	--reject-line-start '$(SWIFT_INPUT_LINE) count with a lost line: [' \
	--expect-line-start '$(SWIFT_INPUT_LINE) count with an operand, diagnostics: [usage: count|]' \
	--expect-line-start '$(SWIFT_INPUT_LINE) count with an operand: exited with 2.' \
	--expect-line-start '$(SWIFT_INPUT_LINE) count without input: exited with 1.' \
	--reject-line-start '$(SWIFT_INPUT_LINE) count without input: [' \
	--expect-line-start '$(SWIFT_INPUT_LINE) echo without input: [ended|]' \
	--expect-line-start '$(SWIFT_INPUT_LINE) echo without input: exited with 1.' \
	--expect-line-start '$(SWIFT_INPUT_LINE) typed without input: [unavailable|unavailable|unavailable|unavailable|]' \
	--expect-line-start '$(SWIFT_INPUT_LINE) typed without input: exited with 0.'

# How the boxes at the two ends of a pipe ended (PipeDemonstration): each checks for itself what its calls gave.
# The kernel panics at the first that ends in another way, in either round, and at a wrong number of lines.
SWIFT_PIPE_LINE := $(SYSTEM_NAME): pipes:
swift-pipe-arguments = \
	--expect-line-start '$(SWIFT_PIPE_LINE) calls: exited with 0.' \
	--expect-line-start '$(SWIFT_PIPE_LINE) sender: exited with 0.' \
	--expect-line-start '$(SWIFT_PIPE_LINE) receiver: exited with 0.' \
	$(foreach end,writer reader,$(foreach way,stopped failed, \
	--expect-line-start '$(SWIFT_PIPE_LINE) $(end) $(way): exited with 0.')) \
	--expect-line-start '$(SWIFT_PIPE_LINE) waiting reader stopped: stopped by its parent.' \
	--expect-line-start '$(SWIFT_PIPE_LINE) waiting writer stopped: stopped by its parent.' \
	--expect-line-start '$(SWIFT_PIPE_LINE) every end came out the same each time' \
	--expect-line-start '$(SWIFT_PIPE_LINE) version: exited with 0.' \
	--expect-line-start '$(SWIFT_PIPE_LINE) its lines counted: exited with 0.' \
	--expect-line-start '$(SWIFT_PIPE_LINE) endless lines: exited with 141.' \
	--expect-line-start '$(SWIFT_PIPE_LINE) writer stopped before room: stopped by its parent.'

# How the boxes of images in page buffers ended (StagedImageDemonstration), in each round. The kernel panics
# when pages stay behind or `version` prints other bytes than the bundled one.
SWIFT_STAGED_LINE := $(SYSTEM_NAME): staged:
swift-staged-arguments = \
	--expect-line-start '$(SWIFT_STAGED_LINE) version: exited with 0.' \
	--expect-line-start '$(SWIFT_STAGED_LINE) shortened: not started: the program is shorter than its headers say.' \
	--expect-line-start '$(SWIFT_STAGED_LINE) damaged: not started: not an ELF file.' \
	--expect-line-start '$(SWIFT_STAGED_LINE) waiting: stopped by its parent.'

SWIFT_APPS_END_LINE := $(SWIFT_APPS_LINE) both rounds left nothing behind

# The lines of the sweeps that end a typed domain at each of its kernel entries or waits (test-domain-stops),
# one for each in order: each line then says how many rounds there were, which varies by a few. Then the line
# of the stop inside an entry, and the start of the one that counts the faults the sweeps made.
STOPS_LINE := $(SYSTEM_NAME): domain stops:
STOPS_FILLER_LINE := $(STOPS_LINE) filler stopped at each kernel entry, and everything came back:
STOPS_FILLER_WAIT_LINE := $(STOPS_LINE) filler stopped at each wait, and everything came back:
STOPS_CHECKER_LINE := $(STOPS_LINE) checker stopped at each kernel entry, and everything came back:
STOPS_CHECKER_WAIT_LINE := $(STOPS_LINE) checker stopped at each wait, and everything came back:
STOPS_PING_LINE := $(STOPS_LINE) ping stopped at each kernel entry, and everything came back:
STOPS_PING_WAIT_LINE := $(STOPS_LINE) ping stopped at each wait, and everything came back:
STOPS_PONG_LINE := $(STOPS_LINE) pong stopped at each kernel entry, and everything came back:
STOPS_PONG_WAIT_LINE := $(STOPS_LINE) pong stopped at each wait, and everything came back:
STOPS_SLEEPER_LINE := $(STOPS_LINE) sleeper stopped at each kernel entry, and everything came back:
STOPS_SLEEPER_WAIT_LINE := $(STOPS_LINE) sleeper stopped at each wait, and everything came back:
STOPS_ENTROPY_LINE := $(STOPS_LINE) entropy stopped at each kernel entry, and everything came back:
STOPS_ENTROPY_WAIT_LINE := $(STOPS_LINE) entropy stopped at each wait, and everything came back:
STOPS_RESTART_LINE := $(STOPS_LINE) counter faulted at each kernel entry, and everything came back:
STOPS_ASKED_LINE := $(STOPS_LINE) counter asked to stop and faulted at each kernel entry, and everything came back:
STOPS_ASKED_WAIT_LINE := $(STOPS_LINE) counter asked to stop at each wait, and everything came back:
STOPS_CONSOLE_LINE := $(STOPS_LINE) a domain waiting in a full console ended
STOPS_FAULTS_LINE := $(STOPS_LINE) faults contained:

# The six lines of the tasks' demonstrations, which the normal boot prints after the threads': the
# text of `lineStart` and the lines' words in Tests/Guest/Boot/TaskDemonstration.swift, whose ten
# tasks increment an actor a hundred times each and whose group sums 1 to `groupLimit`, 100, and in
# Tests/Guest/Boot/TaskSleepDemonstration.swift, whose task sleeps `sleepTicks`, 3, then
# `sleepMilliseconds`, 10, from three points of a tick, and which cancels one task and
# `cancelledGroupSize`, 40, more. test-boot requires all six.
TASK_ACTOR_LINE := $(SYSTEM_NAME): tasks: actor counted 1000
TASK_GROUP_LINE := $(SYSTEM_NAME): tasks: group sum 5050
TASK_SLEEP_LINE := $(SYSTEM_NAME): tasks: slept 3 ticks
TASK_DURATION_LINE := $(SYSTEM_NAME): tasks: slept 10 ms from three points of a tick
TASK_CANCEL_LINE := $(SYSTEM_NAME): tasks: cancelled 41 sleepers
TASK_QUEUE_LINE := $(SYSTEM_NAME): tasks: a sleeper woke while the queue stayed full

# The lines of the boxes' demonstrations (Tests/Guest/Boot/DomainDemonstration.swift, with
# TwinDemonstration and BoxTurnoverDemonstration), each with how its box ended:
# - the first box's line, written at EL0 through its console capability;
# - the C boxes' lines, and the box whose writable code the loader refused;
# - four boxes stopped by a fault: a write and a fetch at the kernel's first page, whose address the
#   recipe reads from the image, a fetch from the box's stack 16 bytes below its top
#   (BoxLayout.stack), and an undefined instruction, the first of the box's program
#   (BoxLayout.programBase);
# - the sandbox's four refusals (Tests/Guest/Programs/Isolation/sandbox.S);
# - the spinner, stopped by its parent;
# - the twins' last rounds, their endings and that they ran interleaved;
# - the boxes that ran in turn and gave everything back.
# The recipes quote each line with single quotes, so no line may hold an apostrophe.
BOX_HELLO_LINE := $(SYSTEM_NAME): box first: hello from EL0
BOX_EXIT_LINE := $(SYSTEM_NAME): box first: exited with 0
BOX_C_HELLO_LINE := $(SYSTEM_NAME): box hello: hello from a box, in C
BOX_C_EXIT_LINE := $(SYSTEM_NAME): box hello: exited with 0
BOX_HEAP_LINE := $(SYSTEM_NAME): box grower: 4 pages of heap, zero and writable
BOX_HEAP_REFUSED_LINE := $(SYSTEM_NAME): box grower: 1000 more pages refused, as the budget holds fewer
BOX_HEAP_PAST_STACK_LINE := $(SYSTEM_NAME): box grower: a heap past the stack refused
BOX_HEAP_EXIT_LINE := $(SYSTEM_NAME): box grower: exited with 0
BOX_HEAP_EDGE_LINE := $(SYSTEM_NAME): box heapedge: the most its budget holds, across a table line, after refusals that changed nothing
BOX_HEAP_EDGE_EXIT_LINE := $(SYSTEM_NAME): box heapedge: exited with 0
BOX_WRITABLE_CODE_LINE := $(SYSTEM_NAME): box writablecode: not started: a segment is both writable and executable
# What primes prints on its one long line: the primes below 1000, longer than the console
# channel holds, which must still arrive as one line. Make joins the continued lines with a space.
PRIMES_BELOW_1000 := 2 3 5 7 11 13 17 19 23 29 31 37 41 43 47 53 59 61 67 71 73 79 83 89 97 101 103 107 109 113 127 \
	131 137 139 149 151 157 163 167 173 179 181 191 193 197 199 211 223 227 229 233 239 241 251 257 \
	263 269 271 277 281 283 293 307 311 313 317 331 337 347 349 353 359 367 373 379 383 389 397 401 \
	409 419 421 431 433 439 443 449 457 461 463 467 479 487 491 499 503 509 521 523 541 547 557 563 \
	569 571 577 587 593 599 601 607 613 617 619 631 641 643 647 653 659 661 673 677 683 691 701 709 \
	719 727 733 739 743 751 757 761 769 773 787 797 809 811 821 823 827 829 839 853 857 859 863 877 \
	881 883 887 907 911 919 929 937 941 947 953 967 971 977 983 991 997
BOX_PRIMES_LINE := $(SYSTEM_NAME): box primes: $(PRIMES_BELOW_1000)
BOX_PRIMES_SUMMARY_LINE := $(SYSTEM_NAME): box primes: 168 primes below 1000, sorted, 4 checks passed
BOX_PRIMES_GOODBYE_LINE := $(SYSTEM_NAME): box primes: the exit handler ran, unflushed
BOX_PRIMES_EXIT_LINE := $(SYSTEM_NAME): box primes: exited with 0
BOX_FPSTATE_LINE := $(SYSTEM_NAME): box fpstate: kept its rounding mode, flags and thread word through calls and ticks
BOX_FPSTATE_EXIT_LINE := $(SYSTEM_NAME): box fpstate: exited with 0
BOX_SHARED_REGISTERS_LINE := $(SYSTEM_NAME): box fpstate: the kernel kept its own floating-point control, flags and thread word
BOX_INTRUDER_LINE_START := $(SYSTEM_NAME): box intruder: stopped by a fault: write at
BOX_HIJACKER_LINE_START := $(SYSTEM_NAME): box hijacker: stopped by a fault: execute at
BOX_STACKRUNNER_LINE := $(SYSTEM_NAME): box stackrunner: stopped by a fault: execute at 0x000000fffffffff0
BOX_UNDEFINED_LINE := $(SYSTEM_NAME): box undefined: stopped by a fault: undefined instruction at 0x0000008000000000
BOX_SANDBOX_HANDLE_LINE := $(SYSTEM_NAME): box sandbox: handle 7 refused, as it was never granted
BOX_SANDBOX_KERNEL_LINE := $(SYSTEM_NAME): box sandbox: kernel memory refused as a buffer
BOX_SANDBOX_UNMAPPED_LINE := $(SYSTEM_NAME): box sandbox: a buffer past the end of the box refused
BOX_SANDBOX_CALL_LINE := $(SYSTEM_NAME): box sandbox: call 99 refused, as there is none
BOX_SANDBOX_EXIT_LINE := $(SYSTEM_NAME): box sandbox: exited with 0
BOX_SPINNER_LINE := $(SYSTEM_NAME): box spinner: stopped by its parent
BOX_FLOODER_LINE := $(SYSTEM_NAME): box flooder: stopped by its parent
BOX_FLOODER_WAIT_LINE := $(SYSTEM_NAME): box flooder: was waiting for room in its console, and ended within a tick of the stop
BOX_LEFT_ROUND_LINE := $(SYSTEM_NAME): box left: round 3, my word still mine
BOX_RIGHT_ROUND_LINE := $(SYSTEM_NAME): box right: round 3, my word still mine
BOX_LEFT_EXIT_LINE := $(SYSTEM_NAME): box left: exited with 0
BOX_RIGHT_EXIT_LINE := $(SYSTEM_NAME): box right: exited with 0
BOX_TWINS_LINE := $(SYSTEM_NAME): boxes left and right: ran interleaved, each keeping its own word at the same address
# The line the twins print when more than one core runs: `atOnceLine` in
# Tests/Guest/Boot/TwinDemonstration.swift. test-boot requires it with QEMU_CORES above 1.
BOX_TWINS_AT_ONCE_LINE := $(SYSTEM_NAME): boxes left and right: ran their code at once, on two cores
BOX_TURNOVER_LINE := $(SYSTEM_NAME): boxes: 300 ran in turn, and every page frame, heap byte, thread stack and identifier came back

# The typed domains' lines (Tests/Guest/Boot/TypedDomainDemonstration.swift, ChannelDemonstration.swift,
# Tests/Guest/Domains/): greeter's own line, its ending, and the kernel's check that its heap and its jobs were its
# own; ping's and pong's lines, among them ping's checks of a cancelled wake and of the slots it sent
# away, and pong's ready line, longer than a console's buffer.
DOMAIN_GREETER_LINE := $(SYSTEM_NAME): domain greeter: hello from a typed domain: 512 numbers summed to 131328 in 4 tasks
DOMAIN_GREETER_END_LINE := $(SYSTEM_NAME): domain greeter: finished
DOMAIN_GREETER_OWN_LINE := $(SYSTEM_NAME): domain greeter: its objects lived in its own heap, all freed by its end, and its \
	jobs ran on its own thread
DOMAIN_PING_LINE := $(SYSTEM_NAME): domain ping: 1000 round trips with pong over a channel of 4, each answered on the \
	sender it carried
DOMAIN_PING_CANCEL_LINE := $(SYSTEM_NAME): domain ping: a wait cancelled with its task threw cancelled
DOMAIN_PING_WAKE_LINE := $(SYSTEM_NAME): domain ping: a woken sender cancelled before it sent let the next one through
DOMAIN_PING_CHARGE_LINE := $(SYSTEM_NAME): domain ping: channels sent away inside messages still counted against its 40 \
	slots: refused after
DOMAIN_PONG_READY_LINE := $(SYSTEM_NAME): domain pong: ready for requests: pong pong
DOMAIN_PONG_LINE := $(SYSTEM_NAME): domain pong: answered 1000 requests on the console ping handed it
DOMAIN_PING_END_LINE := $(SYSTEM_NAME): domain ping: finished
DOMAIN_PONG_END_LINE := $(SYSTEM_NAME): domain pong: finished
DOMAIN_CHANNELS_LINE := $(SYSTEM_NAME): domains ping and pong: every capability closed, no job left or woken late, and \
	the task ping left waiting forgotten with its heap

# The contained faults' lines (Tests/Guest/Boot/ContainmentDemonstration.swift, Tests/Guest/Domains/Faulter and
# Tests/Guest/Domains/Watcher): the watcher's wait, how each of the five faulters ended, and the turnover's line.
DOMAIN_WATCHER_LINE := $(SYSTEM_NAME): domain watcher: its channel closed when the domain holding the sender faulted
DOMAIN_OVERFLOW_END_LINE := $(SYSTEM_NAME): domain overflow: stopped by a fault: a run-time check failed at 0x
DOMAIN_INDEX_END_LINE := $(SYSTEM_NAME): domain index: stopped by a fault: a run-time check failed at 0x
DOMAIN_RECURSION_END_LINE := $(SYSTEM_NAME): domain recursion: stopped by a fault: its stack overflowed at 0x
DOMAIN_HOG_END_LINE := $(SYSTEM_NAME): domain hog: stopped by a fault: its heap ran out, asking for
DOMAIN_DIVER_END_LINE := $(SYSTEM_NAME): domain diver: stopped by a fault: its stack overflowed at 0x
DOMAIN_WATCHER_END_LINE := $(SYSTEM_NAME): domain watcher: finished
DOMAIN_TURNOVER_LINE := $(SYSTEM_NAME): domains: 200 faulted in turn; every page frame, heap byte, thread stack and \
	capability came back, and no task leaked into another thread

# The supervised domains' lines (Tests/Guest/Boot/SupervisionDemonstration.swift, Tests/Guest/Domains/Spinner,
# Tests/Guest/Domains/Counter and Tests/Guest/Domains/Client): the spinner stopped while the others ran, the counter
# restarted with its receiver, the client answered across the restart, the crasher given up on.
DOMAIN_SPINNER_END_LINE := $(SYSTEM_NAME): domain spinner: life 1 stopped by its parent
DOMAIN_SPINNER_BESIDE_LINE := $(SYSTEM_NAME): domain spinner: spun without awaiting for ticks, while other domains ran \
	their jobs beside it
DOMAIN_CLIENT_LINE := $(SYSTEM_NAME): domain client: asked the counter 10 times, got 10 answers across 1 restart
DOMAIN_COUNTER_FAULT_LINE := $(SYSTEM_NAME): domain counter: life 1 stopped by a fault: a run-time check failed at 0x
DOMAIN_COUNTER_END_LINE := $(SYSTEM_NAME): domain counter: life 2 finished
DOMAIN_CLIENT_END_LINE := $(SYSTEM_NAME): domain client: life 1 finished
DOMAIN_CRASHER_LAST_LINE := $(SYSTEM_NAME): domain crasher: life 4 stopped by a fault: a run-time check failed at 0x
DOMAIN_CRASHER_GAVE_UP_LINE := $(SYSTEM_NAME): domain crasher: its supervisor gave up after 3 restarts in 100 ticks
DOMAIN_SUPERVISED_LINE := $(SYSTEM_NAME): domains under supervision: every capability and thread stack came back

# The lines of waits for a moment on a clock (Tests/Guest/Boot/Timing/DeadlineDemonstration.swift, beside it
# SetClockChecks.swift, and Tests/Guest/Domains/Sleeper): the checks on a clock the kernel sets, then
# sleeper's two lives on the machine's counter and what the kernel saw of the clock after each.
CLOCK_SET_LINE := $(SYSTEM_NAME): clocks: every wait ended once, at its moment or before it, and none was left
DOMAIN_SLEEPER_FIRST_LINE := $(SYSTEM_NAME): domain sleeper: faults on purpose while it waits for a deadline
DOMAIN_SLEEPER_LINE := $(SYSTEM_NAME): domain sleeper: slept to its deadlines, took messages before theirs, and \
	cancelled waits threw cancelled
DOMAIN_SLEEPER_FORGOTTEN_LINE := $(SYSTEM_NAME): domain sleeper: its first life faulted while it waited for a deadline, \
	and its clock forgot the wait
DOMAIN_SLEEPER_RETURNED_LINE := $(SYSTEM_NAME): domain sleeper: its second life finished on the same clock, which forgot \
	the two tasks it left waiting

# The driver domain's lines (Tests/Guest/Boot/ClockDemonstration.swift and Domains/Drivers/Clock): the
# clock's two lives over the real-time clock, and what the kernel saw of its line between and after.
DOMAIN_CLOCK_FIRST_LINE := $(SYSTEM_NAME): domain clock: set an alarm, and faults on purpose while it waits for it
DOMAIN_CLOCK_ALARMS_LINE := $(SYSTEM_NAME): domain clock: woke at the alarm its first life left, then at its own, set \
	for the next second
DOMAIN_CLOCK_TAKEN_BACK_LINE := $(SYSTEM_NAME): domain clock: its first life faulted while it waited, and its line came \
	back disabled with nobody waiting
DOMAIN_CLOCK_RETURNED_LINE := $(SYSTEM_NAME): domain clock: its second life finished, and its registers and line came back

# The page buffers' lines (Tests/Guest/Boot/BufferDemonstration.swift, Tests/Guest/Domains/Filler and
# Tests/Guest/Domains/Checker): one buffer passed both ways, the allowance, a buffer left queued and a page held
# through a fault, and what the kernel saw after.
DOMAIN_FILLER_PASSES_LINE := $(SYSTEM_NAME): domain filler: passed 16 KiB of zeroed pages to the checker and back 50 \
	times, every byte as written
DOMAIN_FILLER_ALLOWANCE_LINE := $(SYSTEM_NAME): domain filler: was refused past its allowance; a buffer it dropped gave \
	its pages back, zeroed again
DOMAIN_FILLER_QUEUED_LINE := $(SYSTEM_NAME): domain filler: ends with a buffer queued in a channel nobody reads
DOMAIN_CHECKER_LINE := $(SYSTEM_NAME): domain checker: checked every byte the filler wrote and wrote its own, then \
	faults on purpose holding a page
DOMAIN_FILLER_END_LINE := $(SYSTEM_NAME): domain filler: finished
DOMAIN_CHECKER_FAULT_LINE := $(SYSTEM_NAME): domain checker: stopped by a fault: a run-time check failed at 0x
DOMAIN_BUFFER_FRAMES_LINE := $(SYSTEM_NAME): domains filler and checker: passed one 16 KiB buffer 100 times, and the \
	kernel got it back on the frames it took for it
DOMAIN_BUFFER_RETURNED_LINE := $(SYSTEM_NAME): domains filler and checker: every page frame and slot came back, from a \
	queued buffer and a fault

# The virtio device's lines (Tests/Guest/Boot/EntropyDemonstration.swift and Domains/Drivers/Entropy): the
# supervised entropy domain's first life faulting with a page out, its next life on a fresh grant,
# the request of that life the kernel refused, its's fills and its waits for the device's interrupt, and
# what the kernel saw of the driver domains' holdings after.
DOMAIN_ENTROPY_FIRST_LINE := $(SYSTEM_NAME): domain entropy: gave the device a page to fill, and faults on purpose \
	before it takes it back
DOMAIN_ENTROPY_TAKEN_BACK_LINE := $(SYSTEM_NAME): domain entropy: its first life faulted with a page out, and its next \
	life started on a fresh grant, the device reset and its allowance whole
DOMAIN_ENTROPY_REFUSED_LINE := $(SYSTEM_NAME): domain entropy: the kernel refused a request whose written segments \
	overlap, and its page came back
DOMAIN_ENTROPY_FILLS_LINE := $(SYSTEM_NAME): domain entropy: the device filled 4 KiB with random bytes, 3 times, each \
	different
DOMAIN_ENTROPY_INTERRUPTS_LINE := $(SYSTEM_NAME): domain entropy: its second life waited for the device, and woke at \
	its interrupts, one for each wait

# The disk's lines (Tests/Guest/Boot/Storage/DiskDemonstration.swift, Domains/Drivers/Disk and
# Tests/Guest/Domains/Scribe): the kernel's refusal of a configuration field outside the device's window, the disk's
# size from its device's configuration, the device's failed read past the end, the scribe's reads and writes through the
# disk, the read past the end the disk refused, and how both ended.
DOMAIN_DISK_WINDOW_LINE := $(SYSTEM_NAME): domain disk: the kernel refused a configuration field outside the window \
	of its device
DOMAIN_DISK_SIZE_LINE := $(SYSTEM_NAME): domain disk: found 8192 sectors of 512 bytes, writable, with a write cache it \
	flushes
DOMAIN_DISK_STATUS_LINE := $(SYSTEM_NAME): domain disk: its device failed a read past the end of the disk, and the \
	status said so
DOMAIN_SCRIBE_LINE := $(SYSTEM_NAME): domain scribe: read 64 KiB the host wrote, every byte as written, and wrote 64 KiB back
DOMAIN_SCRIBE_REFUSED_LINE := $(SYSTEM_NAME): domain scribe: the disk refused a read past its end before its device saw \
	it, and gave its buffer back
DOMAIN_DISK_SERVED_LINE := $(SYSTEM_NAME): domain disk: served 5 requests, 3 of them on its device, and finished when its \
	client let go
DOMAIN_SCRIBE_END_LINE := $(SYSTEM_NAME): domain scribe: finished
DOMAIN_DISK_END_LINE := $(SYSTEM_NAME): domain disk: finished

# The store's lines (Tests/Guest/Boot/Storage/StorageDemonstration.swift, Domains/Services/Storage,
# Tests/Guest/Domains/Author and Tests/Guest/Domains/Reader): what the storage domain found in its blocks, what the
# author found, its commit, its dropped transaction, its diary refused through its other collection, its cancelled
# commit, and its way back to the first edition; what the reader read, what it was refused, and what its snapshots show
# in the end; and how they ended. What the domains found, the commits and the edition read differ between the boots on
# an image (test-store).
STORE_EMPTY_LINE := $(SYSTEM_NAME): domain storage: opened an empty store of 3 MiB
STORE_NO_DOCUMENT_LINE := $(SYSTEM_NAME): domain author: found no document of its own, and writes the first
STORE_LARGE_EMPTY_LINE := $(SYSTEM_NAME): domain storage: opened an empty store of 1048575 MiB
STORE_LARGE_KEPT_LINE := $(SYSTEM_NAME): domain storage: opened a store of 1048575 MiB, published 5 times, with room for
STORE_FIRST_COMMIT_LINE := $(SYSTEM_NAME): domain author: committed edition 1 as revision 1 and read it back, and the \
	snapshot opened before shows none of it
STORE_KEPT_LINE := $(SYSTEM_NAME): domain storage: opened a store of 3 MiB, published 5 times, with room for
STORE_DOCUMENT_LINE := $(SYSTEM_NAME): domain author: found edition 1 of its document, kept since the last boot
STORE_NEXT_COMMIT_LINE := $(SYSTEM_NAME): domain author: committed edition 2 as revision 4 and read it back, and the \
	snapshot opened before shows none of it
STORE_FORWARD_LINE := $(SYSTEM_NAME): domain author: found edition 1 of its document, which a boot went back to, and goes \
	forward from edition 2
STORE_THIRD_COMMIT_LINE := $(SYSTEM_NAME): domain author: committed edition 3 as revision 7 and read it back, and the \
	snapshot opened before shows none of it
STORE_BACK_LINE := $(SYSTEM_NAME): domain author: went back to edition 1 as revision
STORE_FIRST_BACK_LINE := $(STORE_BACK_LINE) 3, and revision 2 still holds edition 1
STORE_NEXT_BACK_LINE := $(STORE_BACK_LINE) 6, and revision 5 still holds edition 2
STORE_THIRD_BACK_LINE := $(STORE_BACK_LINE) 9, and revision 8 still holds edition 3
STORE_DROPPED_LINE := $(SYSTEM_NAME): domain author: was refused a second transaction beside its first, \
	dropped that, and the next began where it had
STORE_CANCELLED_LINE := $(SYSTEM_NAME): domain author: cancelled a commit on its way, and the base of the next \
	transaction told that it was done
STORE_DIARY_LINE := $(SYSTEM_NAME): domain author: was refused its diary from another collection, by a link and by an \
	entry, and a type with a name of the store
STORE_READ_END := by its own right, and the same through a snapshot the author sent
STORE_FIRST_READ_LINE := $(SYSTEM_NAME): domain reader: read edition 1 $(STORE_READ_END)
STORE_NEXT_READ_LINE := $(SYSTEM_NAME): domain reader: read edition 2 $(STORE_READ_END)
STORE_READ_ONLY_LINE := $(SYSTEM_NAME): domain reader: was refused a transaction, and every change it asked for by hand
STORE_GUESS_LINE := $(SYSTEM_NAME): domain reader: was refused a page of the diary the author keeps, though it worked \
	out its digest
STORE_UNCHANGED_END := through both snapshots after two more and the end of the author, and the next by its number
STORE_FIRST_UNCHANGED_LINE := $(SYSTEM_NAME): domain reader: still read revision 1 $(STORE_UNCHANGED_END)
STORE_NEXT_UNCHANGED_LINE := $(SYSTEM_NAME): domain reader: still read revision 4 $(STORE_UNCHANGED_END)
STORE_THIRD_UNCHANGED_LINE := $(SYSTEM_NAME): domain reader: still read revision 7 $(STORE_UNCHANGED_END)
STORE_READER_END_LINE := $(SYSTEM_NAME): domain reader: finished
STORE_SERVED_LINE := $(SYSTEM_NAME): domain storage: served its clients until they let go
STORE_AUTHOR_END_LINE := $(SYSTEM_NAME): domain author: finished
STORE_STORAGE_END_LINE := $(SYSTEM_NAME): domain storage: finished

# The lines of a storage domain whose first life faults in the commit (every boot on an image): the
# author's loss, what it learned from the next life, the fault, and the kernel's word on the lives,
# for each point of a commit (Domains/Services/Storage/StorageFault.swift). Every boot faults before the
# superblock; test-storage-faults at the other points too.
STORE_LOST_IN_COMMIT_LINE := $(SYSTEM_NAME): domain author: lost the storage domain in its commit, and waits for the next
STORE_REPEATED_LINE := $(SYSTEM_NAME): domain author: found its commit not done by the next storage domain, and repeats it
STORE_NOT_REPEATED_LINE := $(SYSTEM_NAME): domain author: found its commit done by the next storage domain, and does not \
	repeat it
STORE_FAULTED_LINE := $(SYSTEM_NAME): domain storage: stopped by a fault: a run-time check failed at 0x
STORE_LIVES_END := , and the next opened the store through the same disk domain
STORE_LIVES_LINE := $(SYSTEM_NAME): storage: its first life faulted in a commit, before its superblock$(STORE_LIVES_END)
STORE_LIVES_FLUSH_LINE := $(SYSTEM_NAME): storage: its first life faulted in a commit, before its first flush$(STORE_LIVES_END)
STORE_LIVES_QUEUED_LINE := $(SYSTEM_NAME): storage: its first life faulted in a commit, with its superblock on its \
	way$(STORE_LIVES_END)
STORE_LIVES_ANSWER_LINE := $(SYSTEM_NAME): storage: its first life faulted after a commit, before its answer$(STORE_LIVES_END)

# The lines of a disk on which the storage domain may open no store, by what is unfit in it
# (test-unfit-disks): the storage domain refuses it, the author finds no store, and the reader gets
# nothing to read.
UNFIT_LINE_START := $(SYSTEM_NAME): domain storage: opened no store:
UNFIT_NOT_NEW := it holds no store and is not marked as new, and is left as it is
UNFIT_FORMAT := its format is not one this domain knows, and is left as it is
unfit-reason-null := $(UNFIT_NOT_NEW)
unfit-reason-read-only := the disk is read-only
unfit-reason-no-flush := the disk has no way to make a write durable
unfit-reason-short := it was given too few blocks
unfit-reason-first-version := $(UNFIT_FORMAT)
unfit-reason-later-version := $(UNFIT_FORMAT)
unfit-reason-two-stores := block 2 is damaged, and is left as it is
unfit-reason-grown := its store was made for 768 blocks, and is left as it is
unfit-reason-torn-mark := $(UNFIT_NOT_NEW)
unfit-reason-other-mark := $(UNFIT_NOT_NEW)
STORE_LOST_LINE := $(SYSTEM_NAME): domain author: lost its store: the storage domain is gone
STORE_UNSENT_LINE := $(SYSTEM_NAME): domain reader: was sent no snapshot: the author is gone

# The lines of a client that reaches every limit of the store (test-storage-limits, Tests/Guest/Domains/Hoarder):
# of an object, of a transaction, of none in a collection, of a collection's policy, of the sessions at
# once, and of all of them together; and that of the storage domain before it, which may make no store.
LIMITS_UNTRUSTED_LINE := $(SYSTEM_NAME): domain storage: opened no store: it holds no store and is not marked as new, and \
	is left as it is
LIMITS_EMPTY_LINE := $(SYSTEM_NAME): domain storage: opened an empty store of 52 MiB
LIMITS_OBJECT_LINE := $(SYSTEM_NAME): domain hoarder: stored an object of 65488 bytes and one of 512 links, and was \
	refused one more of each
LIMITS_TRANSACTION_LINE := $(SYSTEM_NAME): domain hoarder: committed 512 entries for the 256 objects one session is shown, \
	and was refused one more of each, and a second transaction
LIMITS_COLLECTION_LINE := $(SYSTEM_NAME): domain hoarder: grew the collection to 1024 entries, removed 512 at once, and \
	went back with an object it was shown before
LIMITS_POLICY_LINE := $(SYSTEM_NAME): domain hoarder: was refused a transaction by a right that says its collection keeps \
	no history, and read it by that
LIMITS_SESSIONS_LINE := $(SYSTEM_NAME): domain hoarder: opened 4 sessions and was refused one more, and 64 times dropped \
	one and opened the next at once
LIMITS_TOGETHER_LINE := $(SYSTEM_NAME): domain hoarder: filled 4 transactions on as many collections at once, with large \
	values too, was refused a session more, and committed them all
LIMITS_END_LINE := $(SYSTEM_NAME): domain hoarder: finished

# The lines of a client that has the storage domain make room (test-storage-space, Tests/Guest/Domains/Churner): that it
# found every commit, though the storage domain ended while it made room; that a full store takes removals, and
# has room again once the snapshot is gone that kept what was removed; that a client may wait for room; that
# what an open transaction stored stays; and those of the storage domain, which says what it freed, and of the kernel, which says where it faulted.
SPACE_CHURN_LINE := $(SYSTEM_NAME): domain churner: made its commits beside a snapshot of revision
SPACE_LOST_LINE := $(SYSTEM_NAME): domain churner: lost the storage domain, and goes on with the next
SPACE_FULL_LINE := $(SYSTEM_NAME): domain churner: filled the store, and removed 6 leaves there one by one, which a \
	snapshot kept: no room for as many
SPACE_UNPINNED_LINE := $(SYSTEM_NAME): domain churner: found room once it let the snapshot go
SPACE_WAIT_LINE := $(SYSTEM_NAME): domain churner: gave up a wait for room, and was served while it waited again
SPACE_STORED_LINE := $(SYSTEM_NAME): domain churner: committed what it had stored before room was made
SPACE_DONE_LINE := $(SYSTEM_NAME): domain churner: removed every leaf, lost no commit and made none twice
SPACE_LOSS_LINE := $(SYSTEM_NAME): domain churner: lost a commit
SPACE_FREED_LINE := $(SYSTEM_NAME): domain storage: made room
SPACE_FIRST_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted at step 1 of making room, and the next opened
SPACE_LATER_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted at step 333 of making room, and the next opened
SPACE_AWAITED_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted making room that a client waited for, and the \
	next opened

# The lines of a client with values larger than any object (test-large-values, Tests/Guest/Domains/Streamer): that it
# wrote over its own, unseen by others, more than the disk holds; that it wrote a film of 261 pieces, and changed, cut
# and renamed it, all or nothing; that it was refused what it may not ask; that it went back from changes; that a call
# it gave up was done whole or not at all; and that each commit is there once. Then the kernel's, which say where the
# storage domain faulted.
LARGE_REWRITE_LINE := $(SYSTEM_NAME): domain streamer: wrote over what it had not committed, more than the disk holds
LARGE_FILM_LINE := $(SYSTEM_NAME): domain streamer: committed a film of 17011474 bytes, written through one session
LARGE_REFUSED_LINE := $(SYSTEM_NAME): domain streamer: was refused what a large value has not
LARGE_BACK_LINE := $(SYSTEM_NAME): domain streamer: changed the film, went back, and found it as it was
LARGE_CANCELLED_LINE := $(SYSTEM_NAME): domain streamer: gave a write up, which was done whole or not at all
LARGE_CUT_LINE := $(SYSTEM_NAME): domain streamer: changed, cut and renamed the film in one commit, and a snapshot kept it
LARGE_LOST_LINE := $(SYSTEM_NAME): domain streamer: lost the storage domain, and goes on with the next
LARGE_DONE_LINE := $(SYSTEM_NAME): domain streamer: found its commit once, and every byte of it
LARGE_ROOM_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted at step 20 of making room, and the next opened
LARGE_QUEUED_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted in a commit, with its superblock on its way
LARGE_UNDONE_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted in a commit, before its superblock

# The lines of the replayer (test-storage-replay, Tests/Guest/Domains/Replayer), one for each trace it did to its end,
# and the kernel's, which say where the storage domain faulted under it.
REPLAY_DONE_LINE := $(SYSTEM_NAME): domain replayer: replayed trace
REPLAY_QUEUED_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted in commit 20, with its superblock on its way
REPLAY_ROOM_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted at step 100 of making room, and the next opened
REPLAY_FLUSH_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted in commit 25, before its first flush
REPLAY_ANSWER_FAULT_LINE := $(SYSTEM_NAME): storage: its first life faulted after commit 15, before its answer

# The inspector's line after its second scrub (test-storage-recovery, Tests/Guest/Domains/Inspector). What it says of
# its first one depends on the damage: `Tests/Boot/damage-store.py` writes those lines down. The second line is for a
# scrub that gave way to making room (test-storage-space).
RECOVERY_SETTLED_LINE := $(SYSTEM_NAME): domain inspector: gave a scrub up, asked again, and found no copy bad any more
RECOVERY_ANEW_LINE := $(SYSTEM_NAME): domain inspector: asked anew after a scrub gave way to making room

# The screen's lines (Tests/Guest/Boot/DisplayDemonstration.swift, Tests/Guest/Domains/Painter,
# Domains/Services/Compositor and Domains/Drivers/Display): the screen the GPU reports and the frame each life of the
# display attaches, the first life's fault after frame 40, the frames each life showed, the painter's frames back in
# order, how the domains ended, and the kernel's word on the display's lives and on its frames: the first life's frame
# stopped being attached at the reset, and the frame the compositor let go of waited for the device's next reset.
DOMAIN_DISPLAY_MODE_LINE := $(SYSTEM_NAME): domain display: found a 640x480 screen on its first scanout
DOMAIN_DISPLAY_FRAME_LINE := $(SYSTEM_NAME): domain display: attached a frame of 300 pages, and hands it to the compositor
DOMAIN_DISPLAY_FAULT_LINE := $(SYSTEM_NAME): domain display: showed 40 frames, and faults on purpose
DOMAIN_DISPLAY_SHOWN_LINE := $(SYSTEM_NAME): domain display: showed 80 frames
DOMAIN_DISPLAY_FAULTED_LINE := $(SYSTEM_NAME): domain display: stopped by a fault: a run-time check failed at 0x
DOMAIN_DISPLAY_END_LINE := $(SYSTEM_NAME): domain display: finished
DOMAIN_PAINTER_LINE := $(SYSTEM_NAME): domain painter: drew 120 frames into 2 surfaces, and had each frame back in order, \
	shown
DOMAIN_PAINTER_END_LINE := $(SYSTEM_NAME): domain painter: finished
DOMAIN_COMPOSITOR_LINE := $(SYSTEM_NAME): domain compositor: showed frames 1 to 40 and 41 to 120, each run through one \
	life of the display
DOMAIN_COMPOSITOR_END_LINE := $(SYSTEM_NAME): domain compositor: finished
DISPLAY_LIVES_LINE := $(SYSTEM_NAME): display: its first life faulted, and its next life started on a fresh grant over \
	a reset device
DISPLAY_DETACHED_LINE := $(SYSTEM_NAME): display: the frame the first life handed over stopped being attached when the \
	device was reset
DISPLAY_KEPT_LINE := $(SYSTEM_NAME): display: the frame the compositor let go of went back only after its device was reset

# What the kernel saw of the driver domains' holdings after the entropy, the disk and the display
# demonstrations (Tests/Guest/Boot/DriverDemonstration.swift).
DOMAINS_UNDER_DRIVERS_LINE := $(SYSTEM_NAME): domains under drivers: every page frame, buffer and interrupt line came back

# The lines of a display that refuses its screen and ends without a fault (test-display-refused,
# test-short-replies): the compositor finds no display, the painter loses the compositor, and the boot
# goes on.
DISPLAY_REFUSED_MODE_LINE := $(SYSTEM_NAME): domain display: shows only a 640x480 screen
COMPOSITOR_NO_DISPLAY_LINE := $(SYSTEM_NAME): domain compositor: found no display
PAINTER_NO_COMPOSITOR_LINE := $(SYSTEM_NAME): domain painter: lost its compositor

# The lines of the disk's departures on purpose (test-disk-departures,
# Tests/Guest/Boot/Storage/DiskDemonstration.swift): the disk leaves around the scribe's write, request 2, before
# receiving it, with it received and with it served; the scribe finds its answer's channel closed, and the kernel says
# after each round that the scribe ended and the device and every page came back.
DISK_DEPARTURE_BEFORE_LINE := $(SYSTEM_NAME): domain disk: leaves on purpose before it receives request 2
DISK_DEPARTURE_RECEIVED_LINE := $(SYSTEM_NAME): domain disk: leaves on purpose with request 2 received, before serving it
DISK_DEPARTURE_SERVED_LINE := $(SYSTEM_NAME): domain disk: leaves on purpose with request 2 served, before answering it
SCRIBE_LOST_DISK_LINE := $(SYSTEM_NAME): domain scribe: lost its disk: a channel to it closed before its answer came
DISK_LEFT_BEFORE_LINE := $(SYSTEM_NAME): disk: left before receiving request 2; its client ended, and its device and \
	every page came back
DISK_LEFT_RECEIVED_LINE := $(SYSTEM_NAME): disk: left with request 2 received; its client ended, and its device and \
	every page came back
DISK_LEFT_SERVED_LINE := $(SYSTEM_NAME): disk: left with request 2 served; its client ended, and its device and every \
	page came back

# The lines of the drivers whose devices say they wrote a byte less than they did (test-short-replies):
# the entropy domain finds its page filled short, the disk cannot trust the status of its own read
# past the end nor of the scribe's read, and the display, whose screen's information is long enough,
# finds the response to its next command short of a header.
SHORT_ENTROPY_LINE := $(SYSTEM_NAME): domain entropy: the device filled its page short
SHORT_DISK_STATUS_LINE := $(SYSTEM_NAME): domain disk: its device did not say it failed a read past the end of the disk
SHORT_SCRIBE_LINE := $(SYSTEM_NAME): domain scribe: the disk did not read the host
SHORT_DISPLAY_LINE := $(SYSTEM_NAME): domain display: its device answered RESOURCE_CREATE_2D short of a response

# The virtio line (Kernel/Core/Boot/VirtioDiscovery.swift, `lineStart`): the slot of each device the
# kernel drives, found in one pass over the 32 virtio slots, as QEMU_MACHINE_FLAGS places them.
VIRTIO_LINE := $(SYSTEM_NAME): virtio: entropy at 0x000000000a003e00, block at 0x000000000a003c00, gpu at \
	0x000000000a003a00

# How many faults the typed domains of a boot take at EL1 and the kernel contains: four of the five
# ways of ContainmentDemonstration.swift fault the CPU (the fourth, a full heap, is noticed by the
# heap), shown once and warmed up once, then 40 times each in its turnover of 200: 168. Then
# SupervisionDemonstration.swift's counter faults once and its crasher on each of its four starts,
# DeadlineDemonstration.swift's sleeper once, in its first life, ClockDemonstration.swift's clock
# once, in its first life, BufferDemonstration.swift's checker once, holding a page,
# EntropyDemonstration.swift's entropy domain once, in its first life, and
# DisplayDemonstration.swift's display once, in its first life. The exception-log check sets exactly
# these aside.
DOMAIN_CPU_FAULTS := 178

# The faults of a boot whose disk keeps a store: StorageDemonstration.swift's storage domain faults
# once more, in its first life. On the null disk it has no commit to fault in.
STORE_DOMAIN_CPU_FAULTS := 179

# Focused boots omit the unrelated demonstration faults. Each author round loses its
# first storage domain once. The space and large-value tests fault in three of four
# rounds, and the replayer in all four. Limits and refused disks take no faults.
STORAGE_FAULTS_DOMAIN_CPU_FAULTS := 4
STORAGE_SPACE_DOMAIN_CPU_FAULTS := 3
LARGE_VALUES_DOMAIN_CPU_FAULTS := 3
STORAGE_REPLAY_DOMAIN_CPU_FAULTS := 4

# preemption-point: the exception-log check's option naming where a tick that preempts a typed
# domain returns to, `arch_preempted` in the image $(1). Read by the shell when the check runs, as
# the image is built by an earlier line of the same recipe.
preemption-point = --preemption-point "$$($(LLVM_NM) $(1) | awk '$$3 == "arch_preempted" { print "0x" $$1 }')"

# demonstrations-log-flags: the exception-log check's options for a boot of the image $(1) that runs
# every demonstration: its ticks, its boxes' exceptions, its typed domains' contained faults, $(2) of
# them or those of a boot on the null disk, and their preemptions.
demonstrations-log-flags = --interrupts $(TICK_INTERRUPTS) --boxes --domain-faults $(or $(2),$(DOMAIN_CPU_FAULTS)) \
	$(call preemption-point,$(1))

# The boot test's arguments for the store's lines that every boot on an image writes, and those of
# the first boot on it.
store-line-arguments = --expect-line-start '$(STORE_DROPPED_LINE)' --expect-line-start '$(STORE_CANCELLED_LINE)' \
	--expect-line-start '$(STORE_SERVED_LINE)' --expect-line-start '$(STORE_AUTHOR_END_LINE)' \
	--expect-line-start '$(STORE_STORAGE_END_LINE)' --expect-line-start '$(STORE_LOST_IN_COMMIT_LINE)' \
	--expect-line-start '$(STORE_REPEATED_LINE)' --expect-line-start '$(STORE_FAULTED_LINE)' \
	--expect-line-start '$(STORE_LIVES_LINE)' --expect-line-start '$(STORE_DIARY_LINE)' \
	--expect-line-start '$(STORE_READ_ONLY_LINE)' --expect-line-start '$(STORE_GUESS_LINE)' \
	--expect-line-start '$(STORE_READER_END_LINE)'
store-first-line-arguments = --expect-line-start '$(STORE_EMPTY_LINE)' \
	--expect-line-start '$(STORE_NO_DOCUMENT_LINE)' --expect-line-start '$(STORE_FIRST_COMMIT_LINE)' \
	--expect-line-start '$(STORE_FIRST_READ_LINE)' --expect-line-start '$(STORE_FIRST_UNCHANGED_LINE)' \
	--expect-line-start '$(STORE_FIRST_BACK_LINE)' \
	$(store-line-arguments)

# The boot test's arguments for every line above, in $(1), the kernel image.
box-line-arguments = --expect-line-start '$(BOX_HELLO_LINE)' --expect-line-start '$(BOX_EXIT_LINE)' \
	--expect-line-start '$(BOX_C_HELLO_LINE)' --expect-line-start '$(BOX_C_EXIT_LINE)' \
	--expect-line-start '$(BOX_HEAP_LINE)' --expect-line-start '$(BOX_HEAP_REFUSED_LINE)' \
	--expect-line-start '$(BOX_HEAP_PAST_STACK_LINE)' --expect-line-start '$(BOX_HEAP_EXIT_LINE)' \
	--expect-line-start '$(BOX_HEAP_EDGE_LINE)' --expect-line-start '$(BOX_HEAP_EDGE_EXIT_LINE)' \
	--expect-line-start '$(BOX_PRIMES_LINE)' --expect-line-start '$(BOX_PRIMES_SUMMARY_LINE)' \
	--expect-line-start '$(BOX_PRIMES_GOODBYE_LINE)' --expect-line-start '$(BOX_PRIMES_EXIT_LINE)' \
	--expect-line-start '$(BOX_FPSTATE_LINE)' --expect-line-start '$(BOX_FPSTATE_EXIT_LINE)' \
	--expect-line-start '$(BOX_SHARED_REGISTERS_LINE)' \
	--expect-line-start '$(BOX_WRITABLE_CODE_LINE)' \
	--expect-line-start '$(BOX_INTRUDER_LINE_START) $(call probe-address,$(1),__kernel_start)' \
	--expect-line-start '$(BOX_HIJACKER_LINE_START) $(call probe-address,$(1),__kernel_start)' \
	--expect-line-start '$(BOX_STACKRUNNER_LINE)' --expect-line-start '$(BOX_UNDEFINED_LINE)' \
	--expect-line-start '$(BOX_SANDBOX_HANDLE_LINE)' --expect-line-start '$(BOX_SANDBOX_KERNEL_LINE)' \
	--expect-line-start '$(BOX_SANDBOX_UNMAPPED_LINE)' --expect-line-start '$(BOX_SANDBOX_CALL_LINE)' \
	--expect-line-start '$(BOX_SANDBOX_EXIT_LINE)' --expect-line-start '$(BOX_SPINNER_LINE)' \
	--expect-line-start '$(BOX_FLOODER_LINE)' --expect-line-start '$(BOX_FLOODER_WAIT_LINE)' \
	--expect-line-start '$(BOX_LEFT_ROUND_LINE)' --expect-line-start '$(BOX_RIGHT_ROUND_LINE)' \
	--expect-line-start '$(BOX_LEFT_EXIT_LINE)' --expect-line-start '$(BOX_RIGHT_EXIT_LINE)' \
	--expect-line-start '$(BOX_TWINS_LINE)' --expect-line-start '$(BOX_TURNOVER_LINE)' \
	--expect-line-start '$(DOMAIN_GREETER_LINE)' --expect-line-start '$(DOMAIN_GREETER_END_LINE)' \
	--expect-line-start '$(DOMAIN_GREETER_OWN_LINE)' \
	--expect-line-start '$(DOMAIN_PING_LINE)' --expect-line-start '$(DOMAIN_PING_CANCEL_LINE)' \
	--expect-line-start '$(DOMAIN_PING_WAKE_LINE)' --expect-line-start '$(DOMAIN_PING_CHARGE_LINE)' \
	--expect-line-start '$(DOMAIN_PONG_READY_LINE)' \
	--expect-line-start '$(DOMAIN_PONG_LINE)' --expect-line-start '$(DOMAIN_PING_END_LINE)' \
	--expect-line-start '$(DOMAIN_PONG_END_LINE)' --expect-line-start '$(DOMAIN_CHANNELS_LINE)' \
	--expect-line-start '$(DOMAIN_WATCHER_LINE)' --expect-line-start '$(DOMAIN_OVERFLOW_END_LINE)' \
	--expect-line-start '$(DOMAIN_INDEX_END_LINE)' --expect-line-start '$(DOMAIN_RECURSION_END_LINE)' \
	--expect-line-start '$(DOMAIN_HOG_END_LINE)' --expect-line-start '$(DOMAIN_DIVER_END_LINE)' \
	--expect-line-start '$(DOMAIN_WATCHER_END_LINE)' --expect-line-start '$(DOMAIN_TURNOVER_LINE)' \
	--expect-line-start '$(DOMAIN_SPINNER_END_LINE)' --expect-line-start '$(DOMAIN_SPINNER_BESIDE_LINE)' \
	--expect-line-start '$(DOMAIN_CLIENT_LINE)' --expect-line-start '$(DOMAIN_COUNTER_FAULT_LINE)' \
	--expect-line-start '$(DOMAIN_COUNTER_END_LINE)' --expect-line-start '$(DOMAIN_CLIENT_END_LINE)' \
	--expect-line-start '$(DOMAIN_CRASHER_LAST_LINE)' --expect-line-start '$(DOMAIN_CRASHER_GAVE_UP_LINE)' \
	--expect-line-start '$(DOMAIN_SUPERVISED_LINE)' \
	--expect-line-start '$(CLOCK_SET_LINE)' --expect-line-start '$(DOMAIN_SLEEPER_FIRST_LINE)' \
	--expect-line-start '$(DOMAIN_SLEEPER_LINE)' --expect-line-start '$(DOMAIN_SLEEPER_FORGOTTEN_LINE)' \
	--expect-line-start '$(DOMAIN_SLEEPER_RETURNED_LINE)' \
	--expect-line-start '$(DOMAIN_CLOCK_FIRST_LINE)' --expect-line-start '$(DOMAIN_CLOCK_ALARMS_LINE)' \
	--expect-line-start '$(DOMAIN_CLOCK_TAKEN_BACK_LINE)' --expect-line-start '$(DOMAIN_CLOCK_RETURNED_LINE)' \
	--expect-line-start '$(DOMAIN_FILLER_PASSES_LINE)' --expect-line-start '$(DOMAIN_FILLER_ALLOWANCE_LINE)' \
	--expect-line-start '$(DOMAIN_FILLER_QUEUED_LINE)' --expect-line-start '$(DOMAIN_CHECKER_LINE)' \
	--expect-line-start '$(DOMAIN_FILLER_END_LINE)' --expect-line-start '$(DOMAIN_CHECKER_FAULT_LINE)' \
	--expect-line-start '$(DOMAIN_BUFFER_FRAMES_LINE)' --expect-line-start '$(DOMAIN_BUFFER_RETURNED_LINE)' \
	--expect-line-start '$(DOMAIN_ENTROPY_FIRST_LINE)' --expect-line-start '$(DOMAIN_ENTROPY_TAKEN_BACK_LINE)' \
	--expect-line-start '$(DOMAIN_ENTROPY_FILLS_LINE)' --expect-line-start '$(DOMAIN_ENTROPY_INTERRUPTS_LINE)' \
	--expect-line-start '$(DOMAIN_ENTROPY_REFUSED_LINE)' \
	--expect-line-start '$(DOMAIN_DISK_WINDOW_LINE)' --expect-line-start '$(DOMAIN_DISK_SIZE_LINE)' \
	--expect-line-start '$(DOMAIN_DISK_STATUS_LINE)' \
	--expect-line-start '$(DOMAIN_SCRIBE_LINE)' --expect-line-start '$(DOMAIN_SCRIBE_REFUSED_LINE)' \
	--expect-line-start '$(DOMAIN_DISK_SERVED_LINE)' --expect-line-start '$(DOMAIN_SCRIBE_END_LINE)' \
	--expect-line-start '$(DOMAIN_DISK_END_LINE)' \
	--expect-line-start '$(DOMAIN_DISPLAY_MODE_LINE)' --expect-line-start '$(DOMAIN_DISPLAY_FRAME_LINE)' \
	--expect-line-start '$(DOMAIN_DISPLAY_FAULT_LINE)' --expect-line-start '$(DOMAIN_DISPLAY_SHOWN_LINE)' \
	--expect-line-start '$(DOMAIN_DISPLAY_FAULTED_LINE)' --expect-line-start '$(DOMAIN_DISPLAY_END_LINE)' \
	--expect-line-start '$(DOMAIN_PAINTER_LINE)' --expect-line-start '$(DOMAIN_PAINTER_END_LINE)' \
	--expect-line-start '$(DOMAIN_COMPOSITOR_LINE)' --expect-line-start '$(DOMAIN_COMPOSITOR_END_LINE)' \
	--expect-line-start '$(DISPLAY_LIVES_LINE)' --expect-line-start '$(DISPLAY_DETACHED_LINE)' \
	--expect-line-start '$(DISPLAY_KEPT_LINE)' \
	--expect-line-start '$(DOMAINS_UNDER_DRIVERS_LINE)' --expect-line-start '$(VIRTIO_LINE)'

# The reasons the kernel heap's hooks panic with, `earlyAllocationReason` and `exceptionReason` in
# Kernel/Core/Memory/KernelHeap.swift. test-early-allocation and test-interrupt-allocation accept
# these panics and no other.
EARLY_ALLOCATION_PANIC_REASON := allocation before the kernel heap exists
INTERRUPT_ALLOCATION_PANIC_REASON := allocation in exception context

# The line after a domain allocation survives a change of core inside the heap's guard.
EXCEPTION_MIGRATION_LINE := $(SYSTEM_NAME): heap: allocation continued on the core whose interrupt it sampled

# The other interrupt controller's machine: the same flags with a GICv3, which the kernel has no
# driver for. A later `-machine` option is merged into the earlier one.
OTHER_CONTROLLER := gic-version=3

# The reason the kernel panics with on that machine: the inventory finds no node the GICv2 driver
# can claim, so it is the same refusal as the second owner's.
OTHER_CONTROLLER_PANIC_REASON := $(SECOND_OWNER_PANIC_REASON)

# The names QEMU's exception log gives the deliberate faults: a BRK, a data abort and an
# instruction abort (QEMU 11.1.4 target/arm/helper.c, arm_log_exception, excnames[EXCP_BKPT],
# excnames[EXCP_DATA_ABORT] and excnames[EXCP_PREFETCH_ABORT]), and the interrupt the
# interrupt-allocation test panics in (excnames[EXCP_IRQ]).
TRAP_EXCEPTION_NAME := Breakpoint
IRQ_EXCEPTION_NAME := IRQ
FAULT_EXCEPTION_NAME := Data Abort
PREFETCH_EXCEPTION_NAME := Prefetch Abort

# The start of the translation line the normal boot prints, up to its first address: the text of
# `translationLineStart` in Kernel/Core/Boot/KernelMain.swift and the word that names the code.
# test-boot requires it followed by the image's `__text_start`, read from the image as the
# zeroed data's probes are, and `..<`.
TRANSLATION_LINE_START := $(SYSTEM_NAME): translation on: code

# translation-line: the start of the translation line the image $(1) must print.
translation-line = $(TRANSLATION_LINE_START) $(call probe-address,$(1),__text_start)..<

# The CPU test-boot-max boots the normal kernel on: QEMU's `max`, with every feature QEMU has, a
# physical address size above 48 bits and TGran4 = 0b0001. A later `-cpu` replaces the earlier one.
MAX_CPU := max

# The words of the zeroed data that the normal boot fills with ones before the CPU starts, so that
# its pass proves `_start` cleared them: `arch_zeroed_data_first_probe` and
# `arch_zeroed_data_last_probe` in Kernel/Arch/aarch64/Machine/cpu.S.
ZEROED_DATA_PROBES := arch_zeroed_data_first_probe arch_zeroed_data_last_probe

# What QEMU's loader device writes over each probe: eight bytes of ones.
PROBE_POISON := 0xffffffffffffffff
PROBE_POISON_BYTES := 8

# The mnemonics of every exclusive access and atomic memory instruction, as an extended regular
# expression over llvm-objdump's lower-case mnemonic, which test-boot-stub-exclusives refuses in the
# boot stub (Arm DDI 0487 M.d):
# - Load-Exclusive and Store-Exclusive in every size and as pairs, privileged or not: LDXR, LDAXR,
#   STXR, STLXR and their B and H forms, LDXP, LDAXP, STXP, STLXP, LDTXR, STTXR (C3.2.9, C3.2.10);
# - the atomic instructions (C3.2.17): compare-and-swap (CAS…), swap (SWP…), read-check-write
#   (RCW…), and the atomic operations LDADD…, LDCLR…, LDEOR…, LDSET…, LDSMAX…, LDSMIN…, LDUMAX…,
#   LDUMIN…, their floating-point and unprivileged forms, and their ST… aliases.
# With translation off every data access is to Device memory (D8.2.12.1), where the architecture
# does not guarantee an exclusive access works (B2.12.2). QEMU performs them on any memory, so only
# the disassembly can show the boot stub holds none. Swift runs only with translation on, from
# Normal memory, where they work.
EXCLUSIVE_MNEMONICS := ^((ld|st)(a|l)?t?x(r[bh]?|p)|cas[a-z]*|swp[a-z]*|rcw[a-z]*|(ld|st)t?(add|clr|eor|set|smax|smin|umax|umin|fadd|fmax|fmin|bfadd|bfmax|bfmin)[a-z]*)$$

# The boot stub's symbols: the code that runs before translation is on, `_start` and
# `arch_core_start` in Kernel/Arch/aarch64/Boot/boot.S.
BOOT_STUB_SYMBOLS := _start arch_core_start
