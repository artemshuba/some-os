/// The stub of the abandonable half of `Machine` (`Kernel/Arch/aarch64/Threads/Machine+Abandon.swift`).
extension Machine {
    public static var kernelDepth: UInt64 {
        notHosted()
    }

    public static var canAbandon: Bool {
        notHosted()
    }

    public static var threadHeap: UnsafeMutableRawPointer? {
        get { notHosted() }
        set { notHosted() }
    }

    public static var threadHolder: UInt64 {
        get { notHosted() }
        set { notHosted() }
    }

    public static var threadRecord: UnsafeMutableRawPointer? {
        get { notHosted() }
        set { notHosted() }
    }

    public static func runAbandonable(
        _ entry: @convention(c) (UnsafeMutableRawPointer?) -> Void,
        argument: UnsafeMutableRawPointer,
        on stack: borrowing ThreadStack
    ) -> Bool {
        notHosted()
    }

    public static func onKernelStack(_ body: () -> Void) {
        notHosted()
    }

    public static func abandon() -> Never {
        notHosted()
    }

    public static func enterKernel() {
        notHosted()
    }

    public static func leaveKernel() {
        notHosted()
    }
}
