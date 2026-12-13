import Support

/// How a box ended.
enum DomainEnd {
    /// The box called `exit` with this status.
    case exited(status: Int64)

    /// The CPU stopped the box for what it did.
    case faulted(BoxFault)

    /// The box never ran: its address space or its program could not be made.
    case notStarted(BoxError)

    /// Its parent stopped it (``HardwareDomain/stop()``).
    case stopped

    /// Writes how the box ended, without a line ending: "exited with 0", "stopped by a fault: write
    /// at 0x…", "not started: out of page frames", or "stopped by its parent".
    func write<Sink: ByteSink & ~Copyable>(to sink: inout Sink) {
        switch self {
        case .exited(let status):
            sink.write("exited with ")
            sink.write(decimal: status)

        case .faulted(let fault):
            sink.write("stopped by a fault: ")
            fault.write(to: &sink)

        case .notStarted(let error):
            sink.write("not started: ")
            sink.write(error.reason)

        case .stopped:
            sink.write("stopped by its parent")
        }
    }
}
