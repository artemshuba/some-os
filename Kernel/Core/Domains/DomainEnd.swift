import Arch
import Support

/// How a domain ended: a box or a typed domain.
enum DomainEnd {
    /// The box called `exit` with this status.
    case exited(status: Int64)

    /// The typed domain's first task returned.
    case finished

    /// The CPU stopped the box for what it did.
    case faulted(BoxFault)

    /// The kernel stopped the typed domain's own code for a fault it contained.
    case faultedInCode(DomainFault)

    /// The domain never ran, for this reason: a box's address space or program, or a typed domain's
    /// thread, stack or arena, could not be made.
    case notStarted(reason: StaticString)

    /// The kernel refused a box's thread before entering its program. All grants are closed.
    case threadUnavailable(MemoryError)

    /// Its parent stopped it (``HardwareDomain/stop()``).
    case stopped

    /// Whether it is a fault in the typed domain's own code.
    var isFaultInCode: Bool {
        if case .faultedInCode = self {
            return true
        }

        return false
    }

    /// Whether it is the typed domain's first task returning.
    var isFinish: Bool {
        if case .finished = self {
            return true
        }

        return false
    }

    /// Whether it is its parent's stop.
    var isStop: Bool {
        if case .stopped = self {
            return true
        }

        return false
    }

    /// Writes how the domain ended, without a line ending: "exited with 0", "finished", "stopped by a
    /// fault: write at 0x…" or "… a run-time check failed at 0x…", "not started: out of page frames",
    /// or "stopped by its parent".
    func write<Sink: ByteSink & ~Copyable>(to sink: inout Sink) {
        switch self {
        case .exited(let status):
            sink.write("exited with ")
            sink.write(decimal: status)

        case .finished:
            sink.write("finished")

        case .faulted(let fault):
            sink.write("stopped by a fault: ")
            fault.write(to: &sink)

        case .faultedInCode(let fault):
            sink.write("stopped by a fault: ")
            fault.write(to: &sink)

        case .notStarted(let reason):
            sink.write("not started: ")
            sink.write(reason)

        case .threadUnavailable(let error):
            sink.write("not started: ")
            sink.write(error.reason)

        case .stopped:
            sink.write("stopped by its parent")
        }
    }
}
