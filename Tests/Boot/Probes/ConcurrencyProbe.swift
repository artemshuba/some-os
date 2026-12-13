#if SELFTEST_CONCURRENCY_PROBE
    import Drivers
    import Support
    import _Concurrency

    /// The probe of M3 stage S3a: proves that the embedded concurrency runtime built by
    /// `Tools/build-concurrency.sh` links into the kernel and runs tasks. Compiled into `Core` only by
    /// `make test-concurrency-probe`; S3b's executor replaces it.
    ///
    /// One task counts to 1000 on an actor, sums 1 to 100 in a task group, and resumes a checked
    /// continuation; the boot thread runs every job the runtime enqueues until none is left, then
    /// writes one line, which the probe's boot test requires, or panics.
    ///
    /// - Context: Thread, the boot thread.
    enum ConcurrencyProbe {
        /// The jobs the runtime enqueued and nobody ran yet, oldest first.
        ///
        /// Exempt by hand: only the boot thread enqueues and runs jobs, and no handler touches it.
        nonisolated(unsafe) static var jobs: [UnownedJob] = []

        /// What the task found, read after the queue ran dry. Exempt as `jobs` is.
        nonisolated(unsafe) private static var findings = Findings()

        /// How many increments the actor takes, and the number the group sums up to.
        private static let incrementCount = 1000
        private static let groupLimit = 100

        /// What the continuation is resumed with.
        private static let continuationValue = 7

        /// Part of the probe's boot-test interface: `CONCURRENCY_PROBE_LINE` in the Makefile.
        private static let lineStart: StaticString = "SwiftOS: concurrency probe: "

        private static let wrongResultsReason: StaticString = "the probe's task found the wrong results"

        /// Starts the task, runs the jobs, and writes the line.
        static func run(writingTo console: inout Console) {
            Task {
                let counter = Counter()

                for _ in 0..<incrementCount {
                    await counter.increment()
                }

                unsafe findings.counted = await counter.value
                unsafe findings.groupSum = await sum(upTo: groupLimit)
                unsafe findings.resumedWith = await withCheckedContinuation { $0.resume(returning: continuationValue) }
            }

            runJobs()

            guard unsafe findings.counted == incrementCount, unsafe findings.groupSum == 5050,
                unsafe findings.resumedWith == continuationValue
            else {
                panic(wrongResultsReason)
            }

            console.write(lineStart)
            console.write("actor counted ")
            console.write(decimal: UInt64(unsafe findings.counted))
            console.write(", group sum ")
            console.write(decimal: UInt64(unsafe findings.groupSum))
            console.write(", continuation resumed with ")
            console.write(decimal: UInt64(unsafe findings.resumedWith))
            console.write("\n")
        }

        /// Runs the oldest job until there is none, as the generic executor would.
        private static func runJobs() {
            while let job = unsafe jobs.first {
                unsafe jobs.removeFirst()
                unsafe job.runSynchronously(on: ProbeExecutor.shared.asUnownedSerialExecutor())
            }
        }

        /// Sums 1 to `limit`, one child task per number.
        private static func sum(upTo limit: Int) async -> Int {
            await withTaskGroup(of: Int.self) { group in
                for number in 1...limit {
                    group.addTask { number }
                }

                var total = 0
                for await part in group {
                    total += part
                }

                return total
            }
        }
    }

    /// The three numbers the probe's task finds.
    struct Findings {
        var counted = 0
        var groupSum = 0
        var resumedWith = 0
    }

    /// An actor with one counter, so each increment is a hop onto its executor.
    actor Counter {
        var value = 0

        func increment() {
            value += 1
        }
    }

    /// The serial executor the probe's jobs run on: the runtime's generic executor has no Swift
    /// spelling, and a job that starts on this one hops to the actor's as it would from there.
    final class ProbeExecutor: SerialExecutor {
        static let shared = ProbeExecutor()

        func enqueue(_ job: consuming ExecutorJob) {
            unsafe ConcurrencyProbe.jobs.append(UnownedJob(job))
        }
    }

    // MARK: - What the runtime needs from the kernel

    /// The runtime's global executor hook, `SWIFT_CC(swift)` in `ExecutorImpl.h`, which
    /// `@_silgen_name` gives: the job joins the probe's queue.
    @_silgen_name("swift_task_enqueueGlobalImpl")
    func probeEnqueueGlobal(_ job: UnownedJob) {
        unsafe ConcurrencyProbe.jobs.append(job)
    }

    /// `malloc`, over the kernel heap, at the alignment `malloc` promises on AArch64.
    @c(malloc)
    func probeMalloc(_ byteCount: Int) -> UnsafeMutableRawPointer? {
        var result: UnsafeMutableRawPointer? = nil
        _ = unsafe kernelAllocate(&result, probeMallocAlignment, byteCount)
        return unsafe result
    }

    /// The alignment of a `malloc` block: that of `max_align_t` on AArch64.
    private let probeMallocAlignment = 16

    @c(abort)
    func probeAbort() -> Never {
        panic("the concurrency runtime aborted")
    }

    @c(__cxa_pure_virtual)
    func probePureVirtual() -> Never {
        panic("the concurrency runtime called a pure virtual function")
    }

    /// `memset_s`: fills `min(size, count)` bytes; the runtime clears task memory with it.
    @c(memset_s)
    func probeMemsetS(_ destination: UnsafeMutableRawPointer?, _ size: Int, _ value: Int32, _ count: Int) -> Int32 {
        if let destination = unsafe destination {
            unsafe destination.initializeMemory(
                as: UInt8.self, repeating: UInt8(truncatingIfNeeded: value), count: min(size, count))
        }

        return 0
    }

    @c(strlen)
    func probeStrlen(_ string: UnsafePointer<CChar>) -> Int {
        var length = 0
        while unsafe string[length] != 0 {
            length += 1
        }

        return length
    }

    @c(strncpy)
    func probeStrncpy(_ destination: UnsafeMutablePointer<CChar>, _ source: UnsafePointer<CChar>, _ count: Int)
        -> UnsafeMutablePointer<CChar>
    {
        var index = 0
        while index < count, unsafe source[index] != 0 {
            unsafe destination[index] = unsafe source[index]
            index += 1
        }

        while index < count {
            unsafe destination[index] = 0
            index += 1
        }

        return unsafe destination
    }

    /// The runtime's diagnostics: a probe only reaches them on an error, so they stop the boot. A
    /// `va_list` is a 32-byte structure on AArch64, which AAPCS64 passes by reference: a pointer.
    @c(puts)
    func probePuts(_ string: UnsafePointer<CChar>) -> Int32 {
        panic("the concurrency runtime printed a diagnostic")
    }

    @c(vprintf)
    func probeVprintf(_ format: UnsafePointer<CChar>, _ arguments: UnsafeMutableRawPointer?) -> Int32 {
        panic("the concurrency runtime printed a diagnostic")
    }

    @c(vsnprintf)
    func probeVsnprintf(
        _ buffer: UnsafeMutablePointer<CChar>?, _ size: Int, _ format: UnsafePointer<CChar>,
        _ arguments: UnsafeMutableRawPointer?
    ) -> Int32 {
        panic("the concurrency runtime formatted a diagnostic")
    }
#endif
