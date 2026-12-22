#if SELFTEST_CONSOLE_WRITERS
    import Arch
    import Drivers
    import ProgramLibrary
    import ShellSession
    import StoreFormat
    import Support

    /// The proof that a box whose program the image does not carry is refused, and leaves nothing
    /// behind: the console writers kernel carries the direct programs, not the version command. A box
    /// asked to run it, with a console, ends `not started: not in this image`; its console's writer
    /// closes, and the kernel's page frames, heap, thread stacks, slots and box identifiers are the
    /// same after it as before. A box whose program the image carries then runs to its end.
    ///
    /// The rights of a session refuse the command even earlier: it is granted, and its program is missing,
    /// so nothing is made for it. A program of the data disk is granted only where the session's profile says that it
    /// launches those: the desktop's does not, whatever the disk has.
    ///
    /// It writes two lines, and panics instead when something did not come back or the refusal did
    /// not happen.
    ///
    /// - Context: The boot thread of the console writers test, after the scheduler starts.
    enum AbsentProgramDemonstration {
        /// What the kernel holds that a box takes a share of.
        private struct Holdings: Equatable {
            let kernel: KernelHoldings
            let boxIdentifiersInUse: Int

            /// What the kernel holds now.
            static var now: Holdings {
                Holdings(kernel: .now, boxIdentifiersInUse: KernelHeap.boxIdentifiersInUse)
            }
        }

        /// The program this image does not carry: the version command, which only the product's and
        /// the Swift programs' kernels do.
        private static var absentProgram: BundledProgram { .version }

        /// A program this image carries, run after the refusal.
        private static var presentProgram: BundledProgram { .first }

        /// The start of the demonstration's lines.
        ///
        /// Part of the boot-test interface: test-console-writers requires `ABSENT_PROGRAM_LINE` and
        /// `PRESENT_PROGRAM_LINE` in mk/boot-lines.mk.
        private static let lineStart: StaticString = "bundle: "

        private static let admittedReason: StaticString = "a session admitted a command the image does not carry"
        private static let installedReason: StaticString =
            "a session's profile did not decide about an installed program"
        private static let startedReason: StaticString = "a box of a program the image lacks was not refused"
        private static let keptReason: StaticString = "a refused box kept frames, heap, stacks, slots or identifiers"
        private static let failedReason: StaticString = "a box whose program the image carries failed after a refusal"

        /// Asks for the absent program, checks what came back, then runs the present one.
        static func run(writingTo console: inout Console) {
            let before = Holdings.now
            let request = ShellLaunch(unchecked: [Array("version".utf8)])

            guard case .refused(.unavailable, stage: 0) = ShellRights.interactive.decision(on: request),
                Holdings.now == before
            else {
                panic(admittedReason)
            }

            guard decidesAboutInstalledPrograms() else {
                panic(installedReason)
            }

            let refusal = runToEnd("version", running: absentProgram, writingTo: &console)

            guard case .notStarted = refusal else {
                panic(startedReason)
            }

            guard Holdings.now == before else {
                panic(keptReason)
            }

            writeLine("version", endedAs: refusal, then: ", and everything it took came back\n", to: &console)
            let run = runToEnd("first", running: presentProgram, writingTo: &console)

            guard case .exited(status: 0) = run else {
                panic(failedReason)
            }

            writeLine("first", endedAs: run, then: " after the refusal\n", to: &console)
        }

        /// Whether the same installed program is granted by the profile that launches them, and refused by the one
        /// that does not.
        private static func decidesAboutInstalledPrograms() -> Bool {
            let text = "installed"
            let request = ShellLaunch(unchecked: [Array(text.utf8)])

            guard let name = StoreName(text),
                let program = InstalledProgram(
                    name: name, description: text, readsInput: false, imageByteCount: 1,
                    imageDigest: SHA256.digest(of: Array(text.utf8).span))
            else {
                return false
            }

            let entry = ProgramEntry(program)

            guard case .granted = ShellRights.interactive.decision(on: request, installed: [entry]),
                case .refused(.refused, stage: 0) = ShellRights.desktop.decision(on: request, installed: [entry])
            else {
                return false
            }

            return true
        }

        /// Runs `program` in a box named `name` with a console, writes what it writes until its
        /// writer closes, and returns how it ended. Nothing of the box is kept when it returns.
        private static func runToEnd(
            _ name: StaticString, running program: BundledProgram, writingTo console: inout Console
        ) -> DomainEnd {
            let channel = ConsoleChannel(name: name)
            let box = HardwareDomain.start(name, running: program, handing: [.console(channel)])
            channel.drain(into: &console, lineStart: lineStart)
            return box.join()
        }

        /// Writes one line: the box's name, how it ended and `tail`.
        private static func writeLine(
            _ name: StaticString, endedAs ending: DomainEnd, then tail: StaticString, to console: inout Console
        ) {
            console.writeDiagnostic(lineStart)
            console.write(name)
            console.write(" ")
            ending.write(to: &console)
            console.write(tail)
        }
    }
#endif
