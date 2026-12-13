/// Why a box was stopped by the CPU: a synchronous exception from EL0 that is not a call.
///
/// Decoded from the box's syndrome (``BoxException``). It ends the box, never the kernel; its words
/// are what the box's parent reports.
public struct BoxFault: Equatable, Sendable {
    /// What the box did.
    public enum Kind: Equatable, Sendable {
        /// A load the box's mappings do not allow, or that failed otherwise.
        case read

        /// A store the box's mappings do not allow, or that failed otherwise.
        case write

        /// An instruction fetch from memory that is not the box's code.
        case execute

        /// An instruction the CPU does not have, or that EL0 may not run.
        case undefinedInstruction

        /// A branch to an address that is not a multiple of four.
        case misalignedProgramCounter

        /// A load or store through a stack pointer that is not a multiple of 16.
        case misalignedStackPointer

        /// A `BRK` instruction.
        case breakpoint

        /// Any other synchronous exception; the exception class is kept for the report.
        case other(exceptionClass: UInt64)
    }

    public let kind: Kind

    /// The address the access faulted on, for the three aborts when the CPU recorded it.
    public let address: UInt64?

    /// Where the box was: the instruction that faulted.
    public let programCounter: UInt64

    public init(kind: Kind, address: UInt64?, programCounter: UInt64) {
        self.kind = kind
        self.address = address
        self.programCounter = programCounter
    }

    /// Writes the fault in words, without a line ending: "write at 0x…" for an abort whose address
    /// was recorded, "undefined instruction at 0x…" with the pc for the rest.
    public func write<Sink: ByteSink & ~Copyable>(to sink: inout Sink) {
        switch kind {
        case .read: sink.write("read")
        case .write: sink.write("write")
        case .execute: sink.write("execute")
        case .undefinedInstruction: sink.write("undefined instruction")
        case .misalignedProgramCounter: sink.write("misaligned pc")
        case .misalignedStackPointer: sink.write("misaligned stack pointer")
        case .breakpoint: sink.write("breakpoint")
        case .other(let exceptionClass):
            sink.write("exception class ")
            sink.write(hex: UInt8(truncatingIfNeeded: exceptionClass))
        }

        sink.write(" at ")
        sink.write(hex: address ?? programCounter)
    }
}
