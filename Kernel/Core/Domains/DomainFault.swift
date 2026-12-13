import Arch
import Support

/// Why a typed domain's own code was stopped: a fault the kernel contained, which ends that domain
/// alone.
///
/// Only faults that the domain's own code can make without breaking any kernel state are contained:
/// a failed run-time check, the overflow of its thread's stack, and a full arena. Anything else, and
/// any fault in kernel code a domain called, stops the kernel.
enum DomainFault {
    /// A run-time check failed at this instruction: an overflow, an index out of range, a failed
    /// precondition. Embedded Swift keeps no message.
    case runTimeCheckFailed(at: UInt64)

    /// The domain's thread ran past its stack into the guard below it, at this address.
    case stackOverflowed(at: UInt64)

    /// The domain's arena had no room for this many bytes.
    case heapExhausted(byteCount: Int)

    /// The domain fault `fault` is, when the kernel can contain it; nil otherwise.
    init?(_ fault: Fault) {
        if fault.isRunTimeCheckFailure {
            self = .runTimeCheckFailed(at: fault.instructionAddress)
            return
        }

        guard fault.isThreadStackOverflow, let address = fault.accessAddress else {
            return nil
        }

        self = .stackOverflowed(at: address)
    }

    /// Writes what happened, without a line ending: "a run-time check failed at 0x…", "its stack
    /// overflowed at 0x…" or "its heap ran out, asking for 64 bytes".
    func write<Sink: ByteSink & ~Copyable>(to sink: inout Sink) {
        switch self {
        case .runTimeCheckFailed(let address):
            sink.write("a run-time check failed at ")
            sink.write(hex: address)

        case .stackOverflowed(let address):
            sink.write("its stack overflowed at ")
            sink.write(hex: address)

        case .heapExhausted(let byteCount):
            sink.write("its heap ran out, asking for ")
            sink.write(decimal: UInt64(byteCount))
            sink.write(" bytes")
        }
    }
}
