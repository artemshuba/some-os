/// A synchronous exception a box took from EL0, decoded from `ESR_EL1`: a call, or a fault.
///
/// The classes and fields are those of Arm DDI 0487 M.d, D24.2.44 (`ESR_EL1`); every class an EL0
/// program can raise that is not a call stops the box.
public enum BoxException: Equatable, Sendable {
    /// `SVC` from AArch64: a request of the trap interface. The immediate is not part of the
    /// interface, which numbers calls in x8.
    case call

    /// Anything else.
    case fault(BoxFault)

    /// Where `ESR_EL1.EC`, the exception class, starts: bits 31:26.
    private static let exceptionClassShift: UInt64 = 26

    /// The width of `ESR_EL1.EC` once shifted down: six bits.
    private static let exceptionClassMask: UInt64 = 0x3f

    /// EC 0b000000: unknown reason, which an undefined instruction gives.
    private static let unknownReasonClass: UInt64 = 0x00

    /// EC 0b010101: `SVC` executed in AArch64 state.
    private static let supervisorCallClass: UInt64 = 0x15

    /// EC 0b100000: an instruction abort from a lower exception level.
    private static let instructionAbortClass: UInt64 = 0x20

    /// EC 0b100010: a PC alignment fault.
    private static let programCounterAlignmentClass: UInt64 = 0x22

    /// EC 0b100100: a data abort from a lower exception level.
    private static let dataAbortClass: UInt64 = 0x24

    /// EC 0b100110: an SP alignment fault.
    private static let stackPointerAlignmentClass: UInt64 = 0x26

    /// EC 0b111100: a `BRK` instruction in AArch64 state.
    private static let breakpointClass: UInt64 = 0x3c

    /// `ISS.WnR`, bit 6 of a data abort's syndrome: set for a write.
    private static let writeNotReadBit: UInt64 = 1 << 6

    /// `ISS.FnV`, bit 10 of an abort's syndrome: set when `FAR_EL1` does not hold the address.
    private static let addressNotValidBit: UInt64 = 1 << 10

    /// The exception the box took, from its syndrome, the fault address register and the pc the
    /// exception left in `ELR_EL1`.
    public init(syndrome: UInt64, faultAddress: UInt64, programCounter: UInt64) {
        let exceptionClass = (syndrome >> Self.exceptionClassShift) & Self.exceptionClassMask
        let recorded = syndrome & Self.addressNotValidBit == 0 ? faultAddress : nil
        let kind: BoxFault.Kind
        var address: UInt64? = nil

        switch exceptionClass {
        case Self.supervisorCallClass:
            self = .call
            return
        case Self.dataAbortClass:
            kind = syndrome & Self.writeNotReadBit != 0 ? .write : .read
            address = recorded
        case Self.instructionAbortClass:
            kind = .execute
            address = recorded
        case Self.unknownReasonClass: kind = .undefinedInstruction
        case Self.programCounterAlignmentClass: kind = .misalignedProgramCounter
        case Self.stackPointerAlignmentClass: kind = .misalignedStackPointer
        case Self.breakpointClass: kind = .breakpoint
        default: kind = .other(exceptionClass: exceptionClass)
        }

        self = .fault(BoxFault(kind: kind, address: address, programCounter: programCounter))
    }
}
