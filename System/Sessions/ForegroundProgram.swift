import Arch
import ShellSession
import ShellSyntax
import Support

/// Runs one application at a time on behalf of the command interpreter.
///
/// The session drives it in turns, between which it goes on reading the console: each turn gives the
/// child a line when it waits for one, and shows what it wrote. Only this value joins the child.
///
/// - Context: Boot thread, with the scheduler running.
struct ForegroundProgram: ~Copyable {
    /// What is left of a program once it was joined.
    struct Outcome {
        /// What the interpreter is told.
        let reply: ShellResult

        /// Whether what is typed ahead still goes to the next owner. A program that failed on its own may
        /// leave answers meant for it, and they must not run as commands.
        let leavesInput: Bool
    }

    /// How many typed bytes one turn takes at most.
    private static let inputBatch = 64

    /// The life that asked for the program, and the only one that gets its result.
    let endpoint: ShellEndpoint
    let child: HardwareDomain

    private let name: StaticString
    private let output: ConsoleChannel
    private let diagnostics: ConsoleChannel

    /// The child's input; nil for a program that is given none.
    private let input: ConsoleInput?

    /// The line being typed for the child.
    private var line = ConsoleLine()

    /// Whether the console shows an unfinished line.
    private var isMidLine = false

    /// Whether Ctrl+C asked the child to stop.
    private var isCancelled = false

    /// Whether Ctrl+C came at all, even too late to stop the child: what waits was typed after it.
    private var wasInterrupted = false

    /// Whether the child ended and everything it wrote was shown.
    var isOver: Bool { output.isFinished && diagnostics.isFinished }

    /// The child receives the words of its command line, its output at handle 1, its diagnostics at
    /// handle 2 and, when the catalog says so, its input at handle 3.
    init(_ grant: ShellProgram, with words: BoxArguments, for endpoint: ShellEndpoint) {
        self.endpoint = endpoint
        name = grant.name
        output = ConsoleChannel(name: grant.name)
        diagnostics = ConsoleChannel(name: grant.name)
        input = grant.readsInput ? ConsoleInput() : nil
        child = HardwareDomain.start(
            grant.name, running: grant.program, words: words,
            handing: [.console(output), .console(diagnostics), input.map { .input($0) }])
        endpoint.child = child
    }

    /// One turn. Returns whether anything moved, so that the caller knows whether to wait.
    mutating func serve(from typeahead: inout Typeahead, on console: inout BootSession) -> Bool {
        // A terminal that lags behind must not lose what it has not taken yet.
        guard !console.isBehind else {
            return false
        }

        // Asked before anything is shown. A child that waits has written its question by now, so the
        // question is on the console before the echo of the answer, even when both were pasted at once.
        let isWaiting = input?.isWanted == true

        // One buffer of each at most, always in this order, with nothing between them: the order of two
        // writes to different streams is not kept, that within a stream is.
        let hasShownOutput = show(output, on: &console)
        let hasShownDiagnostics = show(diagnostics, on: &console)
        let hasFed = isWaiting && feed(from: &typeahead, on: &console)
        return hasFed || hasShownOutput || hasShownDiagnostics
    }

    /// Ctrl+C: stops the child, whatever it does. One that already ended is left its own ending.
    mutating func cancel(on console: inout BootSession) {
        wasInterrupted = true

        guard !isCancelled, child.endTick == nil else {
            return
        }

        isCancelled = true
        line = ConsoleLine()
        console.write("^C")
        isMidLine = true
        child.stop()
        input?.close()
    }

    /// Writes a line of the session's own, on a line of its own.
    mutating func report(_ message: StaticString, on console: inout BootSession) {
        endLine(on: &console)
        console.write(message)
        console.write("\n")
    }

    /// Shows what is left, waiting for the child to end, joins it and says how it ended.
    consuming func finish(on console: inout BootSession) -> Outcome {
        input?.close()

        while !isOver {
            let hasShownOutput = show(output, on: &console)
            let hasShownDiagnostics = show(diagnostics, on: &console)

            if !hasShownOutput && !hasShownDiagnostics {
                Scheduler.sleep(ticks: 1)
            }
        }

        endLine(on: &console)
        let ending = child.join()
        endpoint.child = nil

        let leavesInput: Bool

        switch ending {
        case .exited: leavesInput = true
        default: leavesInput = wasInterrupted
        }

        // Nobody is left to tell.
        guard endpoint.isLive else {
            return Outcome(reply: .failed, leavesInput: leavesInput)
        }

        return Outcome(reply: result(of: ending, on: &console), leavesInput: leavesInput)
    }

    // MARK: - Private

    /// What the interpreter is told of `ending`, which is reported here when the user has not seen it.
    private func result(of ending: DomainEnd, on console: inout BootSession) -> ShellResult {
        let result: ShellResult

        switch ending {
        case .exited(status: 0): result = .done
        case .stopped where isCancelled: result = .cancelled
        default: result = .failed
        }

        // The instrumented image reports even the endings a user needs no word about to the EFI test.
        #if !EFI_TEST
            if result != .failed { return result }
        #endif

        console.write(name)
        console.write(": ")
        ending.write(to: &console)
        console.write("\n")
        return result
    }

    /// Gives the child what was typed while it waits for a line. Returns whether anything was taken.
    private mutating func feed(from typeahead: inout Typeahead, on console: inout BootSession) -> Bool {
        guard let input, !isCancelled else {
            return false
        }

        var takenCount = 0

        while takenCount < Self.inputBatch, input.isWanted, let byte = typeahead.next() {
            takenCount += 1

            if byte == Typeahead.endOfInput {
                deliver(line.finish(), endingWith: [], to: input, on: &console)
                input.close()
                typeahead.startLine()
            } else {
                take(byte, for: input, on: &console)
            }
        }

        return takenCount > 0
    }

    /// Edits the child's line with `byte`, and delivers the line once it is complete.
    private mutating func take(_ byte: UInt8, for input: ConsoleInput, on console: inout BootSession) {
        let action = line.receive(byte)

        switch action {
        case .echo:
            console.write(byte)
            isMidLine = true

        case .erase:
            console.write("\u{8} \u{8}")

        case .submit, .tooLong, .invalid:
            console.write("\n")
            isMidLine = false
            deliver(action, endingWith: [Typeahead.lineFeed], to: input, on: &console)

        case .ignore, .interrupt:
            break
        }
    }

    /// Hands a finished line to the child, or tells it, and the user, that the line was thrown away.
    private mutating func deliver(
        _ action: ConsoleLine.Action, endingWith ending: [UInt8], to input: ConsoleInput,
        on console: inout BootSession
    ) {
        switch action {
        case .submit(let bytes):
            // The child waits, so its input is empty and has room for the longest line.
            _ = input.deliver(bytes + ending)

        case .tooLong:
            report("Input line too long.", on: &console)
            input.discardLine()

        case .invalid:
            report("Invalid character in input.", on: &console)
            input.discardLine()

        case .ignore, .echo, .erase, .interrupt:
            break
        }
    }

    /// Shows what `channel` has ready. Returns whether it had anything.
    private mutating func show(_ channel: ConsoleChannel, on console: inout BootSession) -> Bool {
        let bytes = channel.takeReady()

        for byte in bytes {
            console.write(byte)
        }

        if let last = bytes.last {
            isMidLine = last != ConsoleChannel.lineFeed
        }

        return !bytes.isEmpty
    }

    private mutating func endLine(on console: inout BootSession) {
        if isMidLine {
            console.write("\n")
            isMidLine = false
        }
    }
}
