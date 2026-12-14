import ArchAssembly
import Support

/// Why the CPU stopped running the kernel's code: an exception the kernel does not return from.
///
/// Made by ``Machine/fault(vector:)`` from the CPU's exception registers. The portable kernel prints
/// it and stops. It answers two questions, what happened and where, and keeps the AArch64
/// exception classes behind them private, so the portable kernel cannot depend on them.
///
/// - Context: Any. Holds values only; reads no register after it is made.
public struct Fault {
    // MARK: - Kinds

    /// What kind of exception it was.
    private enum Kind {
        /// `BRK` with the comment the Swift compiler gives a failed run-time check.
        case runTimeCheckFailed

        /// `BRK` with another comment.
        case breakpoint

        /// An instruction the CPU does not have, or may not run here.
        case undefinedInstruction

        /// A load or a store the CPU could not carry out; `isWrite` says which, `status` why.
        case dataAbort(isWrite: Bool, status: AbortStatus)

        /// An instruction fetch the CPU could not carry out; `status` says why.
        case instructionAbort(status: AbortStatus)

        /// An abort in the unmapped guard page below `stack`: the stack has overflowed.
        case stackOverflow(stack: GuardedStack)

        /// The stack pointer was not 16-byte aligned when it was used.
        case misalignedStackPointer

        /// The program counter was not 4-byte aligned.
        case misalignedProgramCounter

        /// A floating-point or SIMD instruction ran while those trap.
        case floatingPointDisabled

        /// A synchronous exception of a class the kernel has no name for.
        case otherSynchronous

        /// An exception through a vector the kernel never expects to be used; `index` is its
        /// offset in the table divided by 0x80.
        case unexpectedVector(index: UInt64)
    }

    /// Why an abort happened, from its fault status code.
    private enum AbortStatus {
        /// The walk reached an invalid entry: nothing is mapped there.
        case translation

        /// The address is mapped, but not for this access.
        case permission

        /// Any other status: an external abort, an alignment fault and the rest.
        case other
    }

    /// A stack with an unmapped guard page below it.
    private enum GuardedStack {
        /// The stack `kernelMain` runs on.
        case boot

        /// The stack faults are reported on.
        case fault

        /// The stack of the kernel thread in `slot` of the thread-stack region.
        case thread(slot: Int)
    }

    // MARK: - Syndrome layout

    /// The index of the vector the kernel's own synchronous exceptions arrive through: offset
    /// `0x200`, "current Exception level with SP_ELx", divided by the 0x80 bytes of an entry
    /// (Arm DDI 0487 M.d, D1.4.1.6, R_RYXCL).
    private static let synchronousFromKernelVector: UInt64 = 4

    /// The index of the vector a typed domain's own code takes its synchronous exceptions through:
    /// offset `0x000`, "current Exception level with SP_EL0", as that code runs on SP_EL0 (Arm DDI
    /// 0487 M.d, D1.4.1.6, R_RYXCL; `Threads/abandon.S`). Read the same way as the kernel's.
    private static let synchronousFromOwnCodeVector: UInt64 = 0

    /// Where `ESR_EL1.EC`, the exception class, starts: bits 31:26 (Arm DDI 0487 M.d, D24.2.44).
    private static let exceptionClassShift: UInt64 = 26

    /// The width of `ESR_EL1.EC` as a mask once shifted down: six bits (Arm DDI 0487 M.d,
    /// D24.2.44).
    private static let exceptionClassMask: UInt64 = 0x3f

    /// `ESR_EL1.EC` 0b000000: unknown reason, which is what an undefined instruction gives
    /// (Arm DDI 0487 M.d, D24.2.44).
    private static let unknownReasonClass: UInt64 = 0x00

    /// `ESR_EL1.EC` 0b000111: access to SME, SVE, Advanced SIMD or floating-point functionality
    /// trapped, among others by `CPACR_EL1.FPEN` (Arm DDI 0487 M.d, D24.2.44).
    private static let floatingPointTrapClass: UInt64 = 0x07

    /// `ESR_EL1.EC` 0b100001: an instruction abort taken without a change in exception level
    /// (Arm DDI 0487 M.d, D24.2.44).
    private static let instructionAbortClass: UInt64 = 0x21

    /// `ESR_EL1.EC` 0b100010: a PC alignment fault (Arm DDI 0487 M.d, D24.2.44).
    private static let programCounterAlignmentClass: UInt64 = 0x22

    /// `ESR_EL1.EC` 0b100101: a data abort taken without a change in exception level
    /// (Arm DDI 0487 M.d, D24.2.44).
    private static let dataAbortClass: UInt64 = 0x25

    /// `ESR_EL1.EC` 0b100110: an SP alignment fault (Arm DDI 0487 M.d, D24.2.44).
    private static let stackPointerAlignmentClass: UInt64 = 0x26

    /// `ESR_EL1.EC` 0b111100: a `BRK` instruction executed in AArch64 state (Arm DDI 0487 M.d,
    /// D24.2.44).
    private static let breakpointInstructionClass: UInt64 = 0x3c

    /// The comment field of a `BRK`'s syndrome, `ISS` bits 15:0 (Arm DDI 0487 M.d, D24.2.44, "ISS
    /// encoding for an exception from execution of a Breakpoint instruction").
    private static let breakpointCommentMask: UInt64 = 0xffff

    /// The comment of the `BRK` the Swift compiler emits for a failed run-time check: 1. What the
    /// compiler does (observed with Swift 6.4.3: every trap of the kernel is `brk #1`), not a
    /// promise; any other comment still reports as a breakpoint.
    private static let swiftTrapComment: UInt64 = 1

    /// `ISS.WnR`, bit 6 of a data abort's syndrome: set when the access was a write (Arm DDI 0487
    /// M.d, D24.2.44, "ISS encoding for an exception from a Data Abort").
    private static let writeNotReadBit: UInt64 = 1 << 6

    /// `ISS.FnV`, bit 10 of an instruction or data abort's syndrome: set when `FAR_EL1` does not
    /// hold the faulting address, which is then UNKNOWN (Arm DDI 0487 M.d, D24.2.44, "ISS encoding
    /// for an exception from an Instruction Abort" and "... from a Data Abort"; D24.2.47).
    private static let addressNotValidBit: UInt64 = 1 << 10

    /// `ISS.DFSC` or `ISS.IFSC`, bits 5:0 of an abort's syndrome, with its level, bits 1:0, masked
    /// off: what kind of fault it was (Arm DDI 0487 M.d, D24.2.44).
    private static let faultStatusKindMask: UInt64 = 0x3c

    /// The fault status kind `0b0001LL`: a translation fault at level `LL`.
    private static let translationFaultStatus: UInt64 = 0x04

    /// The fault status kind `0b0011LL`: a permission fault at level `LL`.
    private static let permissionFaultStatus: UInt64 = 0x0c

    // MARK: - State

    /// Whether the exception came from code running on `SP_EL0`, a typed domain's own code, through
    /// the vector for that: the only faults the kernel may end a domain for, as anything on `SP_EL1`
    /// is the kernel's code, whoever called it.
    public let isFromOwnCode: Bool

    /// What kind of exception it was.
    private let kind: Kind

    /// The address of the instruction the exception was taken from: `ELR_EL1`.
    private let programCounter: UInt64

    /// The address whose access faulted, `FAR_EL1`, when the CPU recorded one.
    private let address: UInt64?

    /// The whole syndrome, `ESR_EL1`, as the CPU reported it.
    private let syndrome: UInt64

    /// The number of the core that took the exception: the first affinity field of its
    /// `MPIDR_EL1`, read as it is, so a fault on any core can be reported.
    private let core: UInt64

    // MARK: - Description

    /// What happened, in words for a panic message.
    public var reason: StaticString {
        switch kind {
        case .runTimeCheckFailed: "a run-time check failed"
        case .breakpoint: "breakpoint instruction"
        case .undefinedInstruction: "undefined instruction"
        case .dataAbort(isWrite: false, status: .translation): "read of unmapped memory"
        case .dataAbort(isWrite: true, status: .translation): "write to unmapped memory"
        case .dataAbort(isWrite: true, status: .permission): "write to read-only memory"
        case .dataAbort(isWrite: true, status: _): "data abort writing"
        case .dataAbort(isWrite: false, status: _): "data abort reading"
        case .instructionAbort(status: .translation): "execution of unmapped memory"
        case .instructionAbort(status: .permission): "execution of memory that is not code"
        case .instructionAbort(status: _): "instruction abort"
        case .stackOverflow(stack: .boot): "overflow of the boot stack"
        case .stackOverflow(stack: .fault): "overflow of the fault stack"
        case .stackOverflow(stack: .thread): "overflow of a thread's stack"
        case .misalignedStackPointer: "misaligned stack pointer"
        case .misalignedProgramCounter: "misaligned program counter"
        case .floatingPointDisabled: "floating-point instruction while disabled"
        case .otherSynchronous: "unhandled synchronous exception"
        case .unexpectedVector: "exception through an unexpected vector"
        }
    }

    /// Whether a run-time check failed: Swift's `brk #1`.
    public var isRunTimeCheckFailure: Bool {
        if case .runTimeCheckFailed = kind {
            return true
        }

        return false
    }

    /// Whether a kernel thread's stack overflowed into its guard.
    public var isThreadStackOverflow: Bool {
        if case .stackOverflow(stack: .thread) = kind {
            return true
        }

        return false
    }

    /// The address of the instruction the exception was taken from.
    public var instructionAddress: UInt64 {
        programCounter
    }

    /// The address whose access faulted, when the CPU recorded one.
    public var accessAddress: UInt64? {
        address
    }

    // MARK: - Making one

    /// Reads the fault the CPU has just taken through the vector with index `vector`.
    ///
    /// - Context: Only before anything else can take an exception: the next one overwrites the
    ///   registers this reads.
    init(vector: UInt64) {
        let syndrome = arch_fault_syndrome()
        self.syndrome = syndrome
        core = Machine.coreAffinity & Machine.firstAffinityMask
        programCounter = arch_fault_return_address()
        isFromOwnCode = vector == Self.synchronousFromOwnCodeVector

        guard vector == Self.synchronousFromKernelVector || vector == Self.synchronousFromOwnCodeVector else {
            kind = .unexpectedVector(index: vector)
            address = nil
            return
        }

        let decodedKind = Self.kind(of: syndrome)
        let address = Self.recordedAddress(for: decodedKind, syndrome: syndrome)
        self.address = address
        kind = Self.guardedStack(holding: address).map { .stackOverflow(stack: $0) } ?? decodedKind
    }

    // MARK: - Writing

    /// Writes where it happened, after the reason and without a line ending:
    /// ": address 0x…, core n, pc 0x…, syndrome 0x…". The address is there only when the CPU
    /// recorded one; a thread stack's slot, and an unexpected vector's index, come before the core.
    public func writeDetails<Sink: ByteSink & ~Copyable>(to sink: inout Sink) {
        sink.write(":")

        if let address {
            sink.write(" address ")
            sink.write(hex: address)
            sink.write(",")
        }

        if case .stackOverflow(stack: .thread(let slot)) = kind {
            sink.write(" slot ")
            sink.write(decimal: UInt64(slot))
            sink.write(",")
        }

        if case .unexpectedVector(let index) = kind {
            sink.write(" vector ")
            sink.write(decimal: index)
            sink.write(",")
        }

        sink.write(" core ")
        sink.write(decimal: core)
        sink.write(", pc ")
        sink.write(hex: programCounter)
        sink.write(", syndrome ")
        sink.write(hex: syndrome)
    }

    // MARK: - Decoding

    /// The kind of a synchronous exception the kernel took itself, from its syndrome's class.
    private static func kind(of syndrome: UInt64) -> Kind {
        switch (syndrome >> exceptionClassShift) & exceptionClassMask {
        case unknownReasonClass:
            .undefinedInstruction
        case floatingPointTrapClass:
            .floatingPointDisabled
        case instructionAbortClass:
            .instructionAbort(status: abortStatus(of: syndrome))
        case programCounterAlignmentClass:
            .misalignedProgramCounter
        case dataAbortClass:
            .dataAbort(isWrite: syndrome & writeNotReadBit != 0, status: abortStatus(of: syndrome))
        case stackPointerAlignmentClass:
            .misalignedStackPointer
        case breakpointInstructionClass:
            syndrome & breakpointCommentMask == swiftTrapComment ? .runTimeCheckFailed : .breakpoint
        default:
            .otherSynchronous
        }
    }

    /// The faulting address, read from `FAR_EL1`, for the two aborts when their syndrome says the
    /// register is valid. Nil for every other kind, and when it is not valid.
    private static func recordedAddress(for kind: Kind, syndrome: UInt64) -> UInt64? {
        switch kind {
        case .instructionAbort, .dataAbort:
            syndrome & addressNotValidBit == 0 ? arch_fault_address() : nil
        default:
            nil
        }
    }

    /// The kind of fault an abort's status code names.
    private static func abortStatus(of syndrome: UInt64) -> AbortStatus {
        switch syndrome & faultStatusKindMask {
        case translationFaultStatus: .translation
        case permissionFaultStatus: .permission
        default: .other
        }
    }

    /// The stack whose guard page holds `address`, if any. Only an abort records an address, so
    /// only an abort can be an overflow.
    private static func guardedStack(holding address: UInt64?) -> GuardedStack? {
        guard let address else {
            return nil
        }

        let location = PhysicalAddress(address)

        if MemoryMap.bootStackGuard.contains(location) {
            return .boot
        }

        for number in 0..<CoreIndex.limit {
            if let core = CoreIndex(rawValue: number), MemoryMap.faultStackGuard(of: core).contains(location) {
                return .fault
            }
        }

        let threadStacks = ThreadStackLayout(region: MemoryMap.threadStacks)
        return threadStacks.slot(guarding: VirtualAddress(address)).map { .thread(slot: $0) }
    }
}
