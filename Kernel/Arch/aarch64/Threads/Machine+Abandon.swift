import ArchAssembly

extension Machine {
    /// The index of the depth among the thread's words (`abandon.S`).
    private static let depthWord: UInt64 = 1

    /// The index of the portable kernel's number among the thread's words (`abandon.S`).
    private static let holderWord: UInt64 = 3

    /// The index of the resume frame among the thread's words (`abandon.S`).
    private static let resumeFrameWord: UInt64 = 0

    /// What `arch_run_abandonable` returns when its call was abandoned.
    private static let abandonedResult: UInt64 = 1

    /// How many kernel entries the running thread's code is inside: 0 in code the kernel runs as
    /// someone else's (``runAbandonable(_:argument:)``), and in a thread's own code until it raises
    /// it. Each thread has its own; a switch keeps it.
    ///
    /// - Context: Any, a fault's included: it reads no object.
    public static var kernelDepth: UInt64 {
        arch_thread_word(depthWord)
    }

    /// Whether the running thread has a resume point, which ``abandon()`` would return to.
    ///
    /// - Context: Any, a fault's included.
    public static var canAbandon: Bool {
        arch_thread_word(resumeFrameWord) != 0
    }

    /// A pointer the portable kernel keeps per thread, beside the depth and the resume point: the
    /// heap the running code allocates from, or nil. Only stored here, never followed.
    ///
    /// - Context: Any, a fault's included; set in thread context.
    public static var threadHeap: UnsafeMutableRawPointer? {
        get { unsafe arch_thread_heap() }
        set { unsafe arch_set_thread_heap(newValue) }
    }

    /// A number the portable kernel keeps per thread: whose code runs. Only stored here.
    ///
    /// - Context: Any, a fault's included; set in thread context.
    public static var threadHolder: UInt64 {
        get { arch_thread_word(holderWord) }
        set { arch_set_thread_word(holderWord, newValue) }
    }

    /// Calls `entry(argument)` so that a fault in it can be abandoned: saves a resume point, runs
    /// `entry` at depth 0, and returns false when it returns, or true when ``abandon()`` discarded
    /// it. Either way this is one ordinary return, with every register a call keeps as it was.
    ///
    /// Every frame `entry` made is discarded unreturned from when it is abandoned: whatever they
    /// held is never released. So `entry` must hold no counted reference to anything that outlives
    /// it, which is why it is a C function of one pointer.
    ///
    /// - Context: Thread.
    public static func runAbandonable(
        _ entry: @convention(c) (UnsafeMutableRawPointer?) -> Void,
        argument: UnsafeMutableRawPointer
    ) -> Bool {
        unsafe arch_run_abandonable(entry, argument) == abandonedResult
    }

    /// Discards the running code back to the thread's resume point, which then returns true. From a
    /// fault, it also ends the fault's handling in `Arch` and restores the interrupt masks the
    /// resume point saved.
    ///
    /// - Precondition: ``canAbandon``.
    /// - Context: Thread or fault.
    public static func abandon() -> Never {
        arch_abandon()
    }

    /// Raises the running thread's depth by one: code from here is the kernel's, until
    /// ``leaveKernel()``.
    ///
    /// - Context: Thread.
    public static func enterKernel() {
        arch_set_thread_word(depthWord, kernelDepth + 1)
    }

    /// Lowers the depth ``enterKernel()`` raised.
    ///
    /// - Context: Thread.
    public static func leaveKernel() {
        arch_set_thread_word(depthWord, kernelDepth - 1)
    }
}
