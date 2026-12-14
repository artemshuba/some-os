import Support

/// The stub of `Machine+Cores` (`Kernel/Arch/aarch64/Machine/Machine+Cores.swift`): its public
/// interface, which runs nothing. The check of the hosted seam builds against it; see that file for
/// what each member means.
extension Machine {
    public static var coreAffinity: UInt64 {
        notHosted()
    }

    public static var coreIndex: CoreIndex {
        notHosted()
    }

    public static func coreIndex(ofAffinity affinity: UInt64) -> CoreIndex? {
        notHosted()
    }

    public static func startCore(affinity: UInt64, on context: ThreadContext) throws(CoreStartError) {
        notHosted()
    }
}
