import Arch
import ShellSession
import Support

/// Runs one application at a time on behalf of the command interpreter.
struct ForegroundProgram: ~Copyable {
    private let output: ConsoleChannel
    private let endpoint: ShellEndpoint
    let child: HardwareDomain

    /// The boot thread owns the terminal. The child receives only a writer at handle 1, and the words of
    /// its command line.
    init(_ grant: ShellProgram, with words: BoxArguments, for endpoint: ShellEndpoint) {
        self.endpoint = endpoint
        output = ConsoleChannel(name: grant.name)
        child = HardwareDomain.start(
            grant.name, running: grant.program, words: words, handing: [.console(output)])
        endpoint.child = child
    }

    /// Drain before joining so a child waiting for room can finish and close its writer.
    /// - Context: Boot thread, with the scheduler running.
    consuming func finish(on console: inout BootSession) -> ShellResult {
        output.drain(into: &console, lineStart: nil)
        let ending = child.join()
        endpoint.child = nil
        guard endpoint.isLive else { return .failed }

        // The instrumented image reports even successful exits to the EFI test.
        #if !EFI_TEST
            if case .exited(status: 0) = ending { return .done }
        #endif
        console.write(output.name)
        console.write(": ")
        ending.write(to: &console)
        console.write("\n")
        if case .exited(status: 0) = ending { return .done }
        return .failed
    }
}
