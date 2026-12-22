#if SELFTEST_SWIFT_APPS
    import Arch
    import Drivers
    import Support
    import someOS

    /// Runs programs from page buffers: a whole file, which must do what the bundled one does, files the
    /// loader must refuse, and one whose program waits, whose pages must be back by then. After each, the
    /// account that paid for the pages has them all again, while the box is still at hand.
    ///
    /// - Context: The boot thread of the Swift applications test, in each of its rounds.
    enum StagedImageDemonstration {
        /// The bytes of a console, kept to be compared.
        private struct CollectedOutput: ByteSink {
            var bytes: [UInt8] = []

            mutating func write(_ byte: UInt8) {
                bytes.append(byte)
            }
        }

        /// The most pages a copy may take: the frames of one box.
        private static let pageLimit = 64

        /// The ticks a program gets to fill its console. It needs a fraction of one.
        private static let fillTickLimit = 50

        /// The byte put over the first of the ELF magic, 0x7F.
        private static let damagedByte: UInt8 = 0

        private static let lineStart: StaticString = "staged: "
        private static let oversizedReason: StaticString = "an image longer than its buffer was taken"
        private static let keptReason: StaticString = "the pages of a staged image did not come back"
        private static let heldReason: StaticString = "a running program held the pages of its image"
        private static let refusedReason: StaticString = "a whole image was refused"
        private static let neverWaitedReason: StaticString = "a staged program never waited for room in its console"
        private static let outputReason: StaticString = "a staged program printed other bytes than the bundled one"

        static func run(writingTo console: inout Drivers.Console) {
            let account = PageAccount(pageLimit: pageLimit)

            runWhole(paidBy: account, writingTo: &console)
            refuseShortened(paidBy: account, writingTo: &console)
            refuseDamaged(paidBy: account, writingTo: &console)
            refuseOversized(paidBy: account)
            returnPagesBeforeTheEnd(paidBy: account, writingTo: &console)
        }

        /// Compares what `version` prints from its two places.
        private static func runWhole(paidBy account: PageAccount, writingTo console: inout Drivers.Console) {
            let buffer = ImageStaging.copy(of: .version, paidBy: account)
            let expected = output(of: .bundled(.version)).bytes
            let staged = output(of: image(in: buffer, byteCount: byteCount(of: .version)))
            checkPages(of: account)

            guard !expected.isEmpty, staged.bytes == expected else {
                panic(outputReason)
            }

            report("version", endedAs: staged.ending, to: &console)
        }

        /// Leaves out the last byte the loader needs. The buffer still holds it, so only the length tells.
        private static func refuseShortened(paidBy account: PageAccount, writingTo console: inout Drivers.Console) {
            let buffer = ImageStaging.copy(of: .version, paidBy: account)
            let ending = launchEnd(of: buffer, byteCount: loadedByteCount(of: .version) - 1)
            checkPages(of: account)
            report("shortened", endedAs: ending, to: &console)
        }

        private static func refuseDamaged(paidBy account: PageAccount, writingTo console: inout Drivers.Console) {
            var buffer = ImageStaging.copy(of: .version, paidBy: account)
            buffer.withMutableBytes { $0[0] = damagedByte }
            let ending = launchEnd(of: buffer, byteCount: byteCount(of: .version))
            checkPages(of: account)
            report("damaged", endedAs: ending, to: &console)
        }

        /// No image comes of a length its buffer cannot hold, and the buffer goes back at once.
        private static func refuseOversized(paidBy account: PageAccount) {
            let buffer = ImageStaging.copy(of: .version, paidBy: account)
            let byteCount = buffer.byteCount + 1

            // Taken or refused for its headers, its length was believed.
            do throws(ELFError) {
                guard try StagedImage(buffer, byteCount: byteCount) == nil else {
                    panic(oversizedReason)
                }
            } catch {
                panic(oversizedReason)
            }

            checkPages(of: account)
        }

        /// Looks at the account while the program waits for room in a console nobody reads.
        private static func returnPagesBeforeTheEnd(
            paidBy account: PageAccount, writingTo console: inout Drivers.Console
        ) {
            let buffer = ImageStaging.copy(of: .longline, paidBy: account)
            let channel = ConsoleChannel(name: "staged")
            let box = HardwareDomain.start(
                "staged", loading: image(in: buffer, byteCount: byteCount(of: .longline)),
                handing: [.console(channel)])
            var ticksLeft = fillTickLimit

            while !box.isWriting {
                guard ticksLeft > 0 else {
                    panic(neverWaitedReason)
                }

                ticksLeft -= 1
                Scheduler.sleep(ticks: 1)
            }

            guard account.pagesInUse == 0 else {
                panic(heldReason)
            }

            box.stop()
            report("waiting", endedAs: box.join(), to: &console)
        }

        // MARK: - Parts of a run

        /// Runs `image` to its end with a console, and returns what it printed and how it ended.
        private static func output(of image: consuming ProgramImage) -> (bytes: [UInt8], ending: DomainEnd) {
            let channel = ConsoleChannel(name: "staged")
            let box = HardwareDomain.start("staged", loading: image, handing: [.console(channel)])
            var output = CollectedOutput()
            channel.drain(into: &output, lineStart: nil)
            return (output.bytes, box.join())
        }

        private static func image(in buffer: consuming PageBuffer, byteCount: Int) -> ProgramImage {
            do throws(ELFError) {
                guard let image = try StagedImage(buffer, byteCount: byteCount) else {
                    panic(refusedReason)
                }

                return .staged(image)
            } catch {
                panic(refusedReason)
            }
        }

        /// How a launch of a file no box can run ends: without a box, unless the file is taken for an image.
        private static func launchEnd(of buffer: consuming PageBuffer, byteCount: Int) -> DomainEnd {
            do throws(ELFError) {
                guard let image = try StagedImage(buffer, byteCount: byteCount) else {
                    panic(refusedReason)
                }

                return output(of: .staged(image)).ending
            } catch {
                return .notStarted(reason: error.reason)
            }
        }

        private static func byteCount(of program: BundledProgram) -> Int {
            program.bytes?.byteCount ?? 0
        }

        /// How many bytes from the start of the file of `program` its segments reach. Section headers may follow.
        private static func loadedByteCount(of program: BundledProgram) -> Int {
            guard let bytes = program.bytes, let file = try? ELFImage(reading: bytes, within: BoxLayout.programArea)
            else {
                panic(refusedReason)
            }

            return file.segments.reduce(0) { max($0, $1.fileBytes.upperBound) }
        }

        private static func checkPages(of account: PageAccount) {
            guard account.pagesInUse == 0 else {
                panic(keptReason)
            }
        }

        /// Writes how the box of one image ended. The boot test matches a prefix, so the line is delimited.
        private static func report(
            _ name: StaticString, endedAs ending: DomainEnd, to console: inout Drivers.Console
        ) {
            console.writeDiagnostic(lineStart)
            console.write(name)
            console.write(": ")
            ending.write(to: &console)
            console.write(".\n")
        }
    }
#endif
