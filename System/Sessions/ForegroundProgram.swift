import Arch
import ShellSession
import ShellSyntax
import Support

/// Runs one launch at a time on behalf of the command interpreter, and keeps the console for it.
///
/// The session drives it in turns, between which it goes on reading the console: each turn gives the
/// program a line when it waits for one, and shows what it wrote. The boxes belong to a
/// ``ProgramGroup``, which only this value joins. A single command is a group of one.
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

    /// The boxes of the launch.
    private let group: ProgramGroup

    private let output: ConsoleChannel
    private let diagnostics: ConsoleChannel

    /// The program's input; nil for a program that is given none.
    private let input: ConsoleInput?

    /// The line being typed for the program.
    private var line = ConsoleLine()

    /// Whether the console shows an unfinished line.
    private var isMidLine = false

    /// Whether Ctrl+C asked the boxes to stop.
    private var isCancelled = false

    /// Whether Ctrl+C came at all, even too late to stop the boxes: what waits was typed after it.
    private var wasInterrupted = false

    /// The boxes, in the order of their stages.
    var boxes: [HardwareDomain] { group.boxes }

    /// Whether the boxes ended and everything they wrote was shown.
    var isOver: Bool { output.isFinished && diagnostics.isFinished }

    /// The program receives the words of its command line, its output at handle 1, its diagnostics at
    /// handle 2 and, when the catalog says so, its input at handle 3.
    init(_ grant: ShellProgram, with words: BoxArguments, for endpoint: ShellEndpoint) {
        let output = ConsoleChannel(name: grant.name)
        let diagnostics = ConsoleChannel(name: grant.name)
        let input = grant.readsInput ? ConsoleInput() : nil
        let stage = ProgramGroup.Stage(
            grant: grant, words: words,
            capabilities: [.console(output), .console(diagnostics), input.map { .input($0) }])

        self.endpoint = endpoint
        self.output = output
        self.diagnostics = diagnostics
        self.input = input
        group = ProgramGroup(starting: [stage])
        endpoint.programs = group.boxes
    }

    /// One turn. Returns whether anything moved, so that the caller knows whether to wait.
    mutating func serve(from typeahead: inout Typeahead, on console: inout BootSession) -> Bool {
        // A terminal that lags behind must not lose what it has not taken yet.
        guard !console.isBehind else {
            return false
        }

        // Asked before anything is shown. A program that waits has written its question by now, so the
        // question is on the console before the echo of the answer, even when both were pasted at once.
        let isWaiting = input?.isWanted == true

        // One buffer of each at most, always in this order, with nothing between them: the order of two
        // writes to different streams is not kept, that within a stream is.
        let hasShownOutput = show(output, on: &console)
        let hasShownDiagnostics = show(diagnostics, on: &console)
        let hasFed = isWaiting && feed(from: &typeahead, on: &console)
        return hasFed || hasShownOutput || hasShownDiagnostics
    }

    /// Ctrl+C: stops the boxes, whatever they do. Once all have ended, each is left its own ending.
    mutating func cancel(on console: inout BootSession) {
        wasInterrupted = true

        guard !isCancelled, !group.hasEnded else {
            return
        }

        isCancelled = true
        line = ConsoleLine()
        console.write("^C")
        isMidLine = true
        group.stop()
        input?.close()
    }

    /// Writes a line of the session's own, on a line of its own.
    mutating func report(_ message: StaticString, on console: inout BootSession) {
        endLine(on: &console)
        console.write(message)
        console.write("\n")
    }

    /// Shows what is left, waiting for the boxes to end, joins them and says how they ended.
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
        let endpoint = endpoint
        let wasInterrupted = wasInterrupted
        let boxes = group.boxes
        let endings = group.join()
        endpoint.programs = []

        // With the life that asked for the program gone, nobody waits to hear of it.
        if endpoint.isLive {
            Self.tell(endings, of: boxes, on: &console)
        }

        return Self.outcome(of: endings, wasInterrupted: wasInterrupted)
    }

    // MARK: - Private

    /// Writes a line for each box that ended in a way worth telling, in the order of the stages.
    private static func tell(_ endings: [DomainEnd], of boxes: [HardwareDomain], on console: inout BootSession) {
        for (box, ending) in zip(boxes, endings) where isWorthTelling(ShellResult(ending)) {
            console.write(box.name)
            console.write(": ")
            ending.write(to: &console)
            console.write("\n")
        }
    }

    /// What the interpreter is told: the ending of the last box that did not exit with 0, or success.
    private static func outcome(of endings: [DomainEnd], wasInterrupted: Bool) -> Outcome {
        var reply = ShellResult.exited(status: 0)
        var hasExitedEach = true

        for ending in endings {
            let result = ShellResult(ending)

            switch result {
            case .exited(status: 0):
                break

            case .exited:
                reply = result

            default:
                reply = result
                hasExitedEach = false
            }
        }

        // What follows a launch whose box failed on its own may be answers meant for it.
        return Outcome(reply: reply, leavesInput: hasExitedEach || wasInterrupted)
    }

    /// Whether the user is told how a box ended. The instrumented image reports every ending to the
    /// EFI test.
    private static func isWorthTelling(_ result: ShellResult) -> Bool {
        #if EFI_TEST
            true
        #else
            !result.isExpected
        #endif
    }

    /// Gives the program what was typed while it waits for a line. Returns whether anything was taken.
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

    /// Edits the program's line with `byte`, and delivers the line once it is complete.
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

    /// Hands a finished line to the program, or tells it, and the user, that the line was thrown away.
    private mutating func deliver(
        _ action: ConsoleLine.Action, endingWith ending: [UInt8], to input: ConsoleInput,
        on console: inout BootSession
    ) {
        switch action {
        case .submit(let bytes):
            // The program waits, so its input is empty and has room for the longest line.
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
