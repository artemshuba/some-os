import Arch
import ShellSession
import ShellSyntax
import Support

/// Runs one launch at a time on behalf of the command interpreter, and keeps the console for it.
///
/// The session drives it in turns, between which it goes on reading the console: each turn gives the
/// first program a line when it waits for one, and shows what was written to the console. The boxes
/// belong to a ``ProgramGroup``, which only this value joins. A single command is a group of one.
///
/// Programs joined by bars each write their output to a pipe that the next one reads. Only the last one
/// writes to the console's output. Each has diagnostics of its own on the console, and only the first
/// may get what is typed.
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

    /// The name the user typed for each stage, in their order.
    private let names: [[UInt8]]

    /// The boxes of the launch.
    private let group: ProgramGroup

    /// The last program's output.
    private let output: ConsoleChannel

    /// The diagnostics of each program, in the order of the stages.
    private let diagnostics: [ConsoleChannel]

    /// The pipe after each program but the last.
    private let pipes: [BytePipe]

    /// The first program's input; nil for a program that is given none.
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
    var isOver: Bool { output.isFinished && diagnostics.allSatisfy { $0.isFinished } }

    /// Each program receives the words of its command line, its output at handle 1, its diagnostics at
    /// handle 2 and its input at handle 3: a pipe from the program before it, or, for the first one, the
    /// console's input when it is a program that reads. Every pipe and channel is made before any box.
    init(_ stages: [PreparedStage], for endpoint: ShellEndpoint) {
        let last = stages.count - 1
        let output = ConsoleChannel(name: stages[last].boxName)
        let diagnostics = stages.map { ConsoleChannel(name: $0.boxName) }
        let pipes = (0..<last).map { _ in BytePipe() }
        let input = stages[0].readsInput ? ConsoleInput() : nil

        let handed = stages.indices.map { position in
            let writing: Capability = position == last ? .console(output) : .pipeWriter(pipes[position])
            let reading: Capability? = position == 0 ? input.map { .input($0) } : .pipeReader(pipes[position - 1])

            return ProgramGroup.Stage(
                name: stages[position].boxName, image: stages[position].image, words: stages[position].words,
                capabilities: [writing, .console(diagnostics[position]), reading])
        }

        self.endpoint = endpoint
        names = stages.map { $0.name }
        self.output = output
        self.diagnostics = diagnostics
        self.pipes = pipes
        self.input = input
        group = ProgramGroup(starting: handed)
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

        let hasShown = showEach(on: &console)
        let hasFed = isWaiting && feed(from: &typeahead, on: &console)
        return hasFed || hasShown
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
            if !showEach(on: &console) {
                Scheduler.sleep(ticks: 1)
            }
        }

        endLine(on: &console)
        let endpoint = endpoint
        let wasInterrupted = wasInterrupted
        let names = names
        let pipes = pipes
        let endings = Self.excusing(group.join(), writingTo: pipes)
        endpoint.programs = []

        // With the life that asked for the program gone, nobody waits to hear of it.
        if endpoint.isLive {
            Self.tell(endings, of: names, on: &console)
        }

        return Self.outcome(of: endings, wasInterrupted: wasInterrupted)
    }

    // MARK: - Private

    /// The `endings` of the stages, with ``TrapCall/readerGoneStatus`` taken for success from a stage whose
    /// pipe told it that nobody reads any more: the program could only end for it. The same status from
    /// any other stage is the program's own, and stays.
    private static func excusing(_ endings: [DomainEnd], writingTo pipes: [BytePipe]) -> [DomainEnd] {
        endings.enumerated().map { position, ending in
            guard pipes.indices.contains(position), pipes[position].hasRefusedAWrite,
                case .exited(status: TrapCall.readerGoneStatus) = ending
            else {
                return ending
            }

            return .exited(status: 0)
        }
    }

    /// Writes a line for each box that ended in a way worth telling, in the order of the stages, which `names` are
    /// the names of.
    private static func tell(_ endings: [DomainEnd], of names: [[UInt8]], on console: inout BootSession) {
        for (name, ending) in zip(names, endings) where isWorthTelling(ShellResult(ending)) {
            console.write(name)
            console.write(": ")
            ending.write(to: &console)
            console.write("\n")
        }
    }

    /// What the interpreter is told: the ending of the last box that did not exit with 0, or success. A box
    /// without a thread is the exception: the group stopped the others before any ran, so their stop is part
    /// of that refusal and no cancellation, and the launch as a whole had no thread.
    private static func outcome(of endings: [DomainEnd], wasInterrupted: Bool) -> Outcome {
        // What was typed meanwhile is thrown away, as after any failure, unless Ctrl+C came.
        guard !endings.contains(where: { ShellResult($0) == .noThread }) else {
            return Outcome(reply: .noThread, leavesInput: wasInterrupted)
        }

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

    /// Shows one buffer of each channel at most: the output, then the diagnostics in the order of the
    /// stages, with nothing between them. The order of two writes to different streams is not kept, that
    /// within a stream is. Returns whether any had anything.
    private mutating func showEach(on console: inout BootSession) -> Bool {
        var hasShown = show(output, on: &console)

        for channel in diagnostics {
            hasShown = show(channel, on: &console) || hasShown
        }

        return hasShown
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
