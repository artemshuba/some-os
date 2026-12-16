import Support
import someOS

extension ByteSink where Self: ~Copyable {
    /// Starts a diagnostic with the system name. The caller supplies the line ending.
    ///
    /// - Context: Any, including early boot and panic. Only writes static bytes to the sink.
    mutating func writeDiagnostic(_ message: StaticString) {
        write(SystemIdentity.name)
        write(": ")
        write(message)
    }
}
