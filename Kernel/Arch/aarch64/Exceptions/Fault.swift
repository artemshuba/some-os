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

        /// A load or a store the CPU could not carry out; `isWrite` says which.
        case dataAbort(isWrite: Bool)

        /// An instruction fetch the CPU could not carry out.
        case instructionAbort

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

    // MARK: - Syndrome layout

    /// The index of the vector the kernel's own synchronous exceptions arrive through: offset
    /// `0x200`, "current Exception level with SP_ELx", divided by the 0x80 bytes of an entry
    /// (Arm DDI 0487 M.d, D1.4.1.6, R_RYXCL).
    private static let synchronousFromKernelVector: UInt64 = 4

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

    // MARK: - State

    /// What kind of exception it was.
    private let kind: Kind

    /// The address of the instruction the exception was taken from: `ELR_EL1`.
    private let programCounter: UInt64

    /// The address whose access faulted, `FAR_EL1`, when the CPU recorded one.
    private let address: UInt64?

    /// The whole syndrome, `ESR_EL1`, as the CPU reported it.
    private let syndrome: UInt64

    // MARK: - Description

    /// What happened, in words for a panic message.
    public var reason: StaticString {
        switch kind {
        case .runTimeCheckFailed: "a run-time check failed"
        case .breakpoint: "breakpoint instruction"
        case .undefinedInstruction: "undefined instruction"
        case .dataAbort(isWrite: true): "data abort writing"
        case .dataAbort(isWrite: false): "data abort reading"
        case .instructionAbort: "instruction abort"
        case .misalignedStackPointer: "misaligned stack pointer"
        case .misalignedProgramCounter: "misaligned program counter"
        case .floatingPointDisabled: "floating-point instruction while disabled"
        case .otherSynchronous: "unhandled synchronous exception"
        case .unexpectedVector: "exception through an unexpected vector"
        }
    }

    // MARK: - Making one

    /// Reads the fault the CPU has just taken through the vector with index `vector`.
    ///
    /// - Context: Only before anything else can take an exception: the next one overwrites the
    ///   registers this reads.
    init(vector: UInt64) {
        let syndrome = arch_fault_syndrome()
        self.syndrome = syndrome
        programCounter = arch_fault_return_address()

        guard vector == Self.synchronousFromKernelVector else {
            kind = .unexpectedVector(index: vector)
            address = nil
            return
        }

        kind = Self.kind(of: syndrome)
        address = Self.recordedAddress(for: kind, syndrome: syndrome)
    }

    // MARK: - Writing

    /// Writes where it happened, after the reason and without a line ending:
    /// ": address 0x…, pc 0x…, syndrome 0x…". The address is there only when the CPU recorded one,
    /// and an unexpected vector's index comes before the pc.
    public func writeDetails<Sink: ByteSink & ~Copyable>(to sink: inout Sink) {
        sink.write(":")

        if let address {
            sink.write(" address ")
            sink.write(hex: address)
            sink.write(",")
        }

        if case .unexpectedVector(let index) = kind {
            sink.write(" vector ")
            sink.write(decimal: index)
            sink.write(",")
        }

        sink.write(" pc ")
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
            .instructionAbort
        case programCounterAlignmentClass:
            .misalignedProgramCounter
        case dataAbortClass:
            .dataAbort(isWrite: syndrome & writeNotReadBit != 0)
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
}
