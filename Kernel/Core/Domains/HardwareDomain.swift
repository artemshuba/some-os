import Arch
import Support

/// A hardware domain, a box: a program at EL0 in an address space of its own, holding only the
/// capabilities it was handed.
///
/// A box runs on a kernel thread of its own, which makes its address space, loads its program,
/// runs it and serves its calls, all in thread context. Its calls may wait: the thread blocks, the
/// kernel does not. A fault ends the box, never the kernel. Every interrupt that stops the box makes
/// its thread give way, so a box that never calls still lets the rest run. When the box ends, every
/// page frame and its address space identifier go back, and its slots close, and with them its
/// console channels.
///
/// A class: the box's thread and whoever joins it share one.
///
/// - Context: Thread.
final class HardwareDomain {
    /// How many page frames a box gets, its tables included: 256 KiB.
    private static let budgetPageCount = 64

    /// The register that holds a call's number: x8.
    private static let callNumberRegister = 8

    /// The register that holds a call's result: x0.
    private static let resultRegister = 0

    /// The register that holds the word the box starts with: x0, as the first argument of a call.
    private static let argumentRegister = 0

    /// The register that holds how many words a box with ``BoxArguments`` starts with: x1.
    private static let wordCountRegister = 1

    /// The register that holds the address of the list of those words: x2.
    private static let wordListRegister = 2

    /// The interrupt path's record for a box whose holder had no holder word. None does: a box's
    /// holder is always a domain's.
    private static let noHolderWord: UInt64 = 0

    private static let unendedReason: StaticString = "a joined box has no ending"

    /// Why a box whose program the image does not carry never started.
    private static let absentProgramReason: StaticString = "not in this image"

    /// The box's name, for its thread and its lines.
    let name: StaticString

    /// The tick at which the box first ran; nil until it has.
    private(set) var startTick: UInt64?

    /// The tick at which the box last left the CPU for good; nil until it has.
    private(set) var endTick: UInt64?

    /// How many times an interrupt took the CPU from the box.
    private(set) var interruptionCount = 0

    /// Whether the box was waiting in a console write when its parent asked it to stop.
    private(set) var wasWritingWhenStopped = false

    #if SELFTEST_SWIFT_APPS
        /// How many pages the box's heap has taken.
        private(set) var heapPageCount: UInt64 = 0

        /// How many times the box asked for heap pages and was refused.
        private(set) var heapRefusalCount = 0
    #endif

    /// What the box runs.
    private let program: BundledProgram

    /// The word the box starts with in x0.
    private let argument: UInt64

    /// The words the box starts with; nil for a program that is given none.
    private let words: BoxArguments?

    /// The box as a holder of slots.
    let holder: SlotHolder

    /// What the box may use.
    private let handles: BoxHandles

    /// The console channel a write of the box waits on, while it does.
    private var writingTo: ConsoleChannel?

    /// The console's input a read of the box waits on, while it does.
    private var readingFrom: ConsoleInput?

    /// The box's thread, absent when the scheduler refused its stack.
    private var thread: KernelThread?

    /// How the box ended, once it has.
    private var ending: DomainEnd?

    /// Whether the parent asked the box to stop (``stop()``).
    private var isStopRequested = false

    /// The end of the box's heap: the first page above its program, until `growHeap` maps more.
    private var heapEnd = BoxLayout.programBase

    /// Whether the box is in a console write. Seen from another thread, it waits for room there: the
    /// write runs under the kernel lock, which it gives up only to wait.
    var isWriting: Bool { writingTo != nil }

    /// Whether the box is in a read of the console's input.
    var isReading: Bool { readingFrom != nil }

    private init(
        name: StaticString, program: BundledProgram, argument: UInt64, words: BoxArguments?,
        capabilities: [Capability?]
    ) {
        let holder = DomainRegistry.newHolder()
        self.name = name
        self.program = program
        self.argument = argument
        self.words = words
        self.holder = holder
        handles = BoxHandles(handing: capabilities, to: holder)
    }

    /// Checks the table of the programs the image carries, once, before any box can start one of
    /// them, and panics with what is wrong otherwise: the image was linked wrong.
    ///
    /// - Context: Boot, once the kernel heap is up: the list of programs the table is checked against
    ///   is made there.
    static func verifyBundle() {
        do {
            try BundledProgram.verifyTable()
        } catch {
            panic(error.reason)
        }
    }

    /// A box named `name` that runs `program` with `capabilities` and nothing else, started on a
    /// thread of its own with `argument` in x0, or the program's own (`BundledProgram.argument`). With
    /// `words`, it starts with them on its stack, their count in x1 and their list's address in x2;
    /// without, both registers are zero. A nil among `capabilities` leaves its handle naming nothing.
    /// If there is no stack, its writers close before return and joining reports the refusal.
    static func start(
        _ name: StaticString,
        running program: BundledProgram,
        argument: UInt64? = nil,
        words: BoxArguments? = nil,
        handing capabilities: [Capability?]
    ) -> HardwareDomain {
        let domain = HardwareDomain(
            name: name, program: program, argument: argument ?? program.argument, words: words,
            capabilities: capabilities)

        do {
            domain.thread = try Scheduler.spawnIfStackFree(name) { domain.ending = domain.live() }
        } catch {
            // No thread will enter live() to close the grants. A parent draining a console before
            // joining must see its writer close even when the child never ran.
            DomainRegistry.end(domain.holder)
            domain.ending = .threadUnavailable(error)
        }

        return domain
    }

    /// Asks the box to stop. It ends with ``DomainEnd/stopped`` when it next leaves the CPU: at the
    /// next interrupt, which comes within a tick, or at once from a write waiting for room in a
    /// console channel or a read waiting for input.
    func stop() {
        isStopRequested = true
        wasWritingWhenStopped = writingTo != nil
        writingTo?.interruptWriter()
        readingFrom?.interruptReader()
    }

    /// Blocks until the box has ended, and says how.
    func join() -> DomainEnd {
        thread?.join()

        guard let ending else {
            panic(Self.unendedReason)
        }

        return ending
    }

    // MARK: - The box's life, on its thread

    /// Makes the box, runs it to its end, and gives back what it had. A program the image does not
    /// carry ends the domain before any of its address space is made.
    private func live() -> DomainEnd {
        defer { DomainRegistry.end(holder) }

        guard let bytes = program.bytes else {
            return .notStarted(reason: Self.absentProgramReason)
        }

        var space: BoxAddressSpace

        do {
            space = try KernelHeap.makeBoxAddressSpace(pageCount: Self.budgetPageCount)
        } catch {
            return .notStarted(reason: error.reason)
        }

        let ending: DomainEnd

        do throws(BoxError) {
            let image = try load(bytes, into: &space)
            ending = serve(&space, startingAt: image)
        } catch {
            ending = .notStarted(reason: error.reason)
        }

        KernelHeap.endBoxAddressSpace(space)
        return ending
    }

    /// Reads the program's bytes as an ELF executable, maps each of its segments for its use with its
    /// file bytes first and zeroes after, and a stack at the top of the region, empty but for the
    /// box's words; returns the image, which says where the program starts. The heap starts empty, on
    /// the page above the last segment.
    ///
    /// - Throws: ``BoxError/invalidProgram(_:)`` when the bytes are not an executable a box can run;
    ///   any error of mapping.
    private func load(_ bytes: MappedBytes, into space: inout BoxAddressSpace) throws(BoxError) -> ELFImage {
        let image: ELFImage

        do {
            image = try ELFImage(reading: bytes, within: BoxLayout.programArea)
        } catch {
            throw .invalidProgram(error)
        }

        for segment in image.segments {
            try space.load(
                ByteSlice(of: bytes, at: segment.fileBytes), at: segment.addresses.lowerBound,
                pageCount: segment.pageCount, for: segment.use)
        }

        try space.load(
            EmptyBytes(), at: BoxLayout.stack.lowerBound, pageCount: BoxLayout.stackPageCount, for: .boxData)

        // The record lies in the stack just mapped, so the copy is refused only if the layout is wrong.
        if let words, !space.write(words, at: BoxArguments.record.lowerBound) {
            throw .outsideRegion
        }

        heapEnd = image.end
        return image
    }

    /// Runs the box from the entry of `image` until it exits, faults or is stopped, serving its calls
    /// and giving way at every interrupt.
    private func serve(_ space: inout BoxAddressSpace, startingAt image: ELFImage) -> DomainEnd {
        let stackTop = words == nil ? BoxLayout.stack.upperBound : BoxArguments.record.lowerBound
        let registers = BoxRegisters(entry: image.entry, stackTop: stackTop)
        registers[general: Self.argumentRegister] = argument

        if let words {
            registers[general: Self.wordCountRegister] = UInt64(words.count)
            registers[general: Self.wordListRegister] = BoxArguments.record.lowerBound.rawValue
        }

        startTick = InterruptPath.tickCount
        defer { endTick = InterruptPath.tickCount }

        while !isStopRequested {
            switch runWithoutKernelLock(space, from: registers) {
            case .interrupt:
                interruptionCount += 1
                Scheduler.yield()

            case .fault(let fault):
                return .faulted(fault)

            case .call:
                if let status = serveCall(in: &space, with: registers) {
                    return .exited(status: status)
                }
            }
        }

        return .stopped
    }

    /// Runs the box at EL0 until it stops, with the kernel lock given up meanwhile, so other cores
    /// run kernel code while it runs; records for the interrupt path which box the core runs.
    ///
    /// Between the release and the box's entry, and between its exit and the take, the thread
    /// touches only its own box: its tree and its registers, which no other thread reaches.
    private func runWithoutKernelLock(_ space: borrowing BoxAddressSpace, from registers: BoxRegisters) -> BoxStop {
        let word = OwnCode.holderWord(of: holder) ?? Self.noHolderWord
        KernelLock.release()
        InterruptPath.noteDomainCode(of: word)
        let stop = Machine.runBox(space, from: registers)
        InterruptPath.noteKernelCode()
        KernelLock.acquire()
        return stop
    }

    // MARK: - Calls

    /// Serves the call in `registers` and puts its result in x0; returns the status when the call
    /// was `exit`.
    private func serveCall(in space: inout BoxAddressSpace, with registers: BoxRegisters) -> Int64? {
        let call: TrapCall

        do {
            call = try TrapCall(
                number: registers[general: Self.callNumberRegister], x0: registers[general: 0],
                x1: registers[general: 1], x2: registers[general: 2])
        } catch {
            registers[general: Self.resultRegister] = error.registerValue
            return nil
        }

        switch call {
        case .exit(let status):
            return status

        case .write(let handle, let buffer):
            guard let channel = handles.console(named: handle) else {
                registers[general: Self.resultRegister] = TrapError.badHandle.registerValue
                return nil
            }

            writingTo = channel
            let written = space.withBytes(of: buffer, for: .read) { bytes in
                channel.write(bytes) { self.isStopRequested }
            }
            writingTo = nil
            registers[general: Self.resultRegister] = written.map { UInt64($0) } ?? TrapError.badAddress.registerValue
            return nil

        case .read(let handle, let buffer):
            registers[general: Self.resultRegister] = read(from: handle, to: buffer, in: space)
            return nil

        case .growHeap(let pageCount):
            let result = growHeap(of: &space, by: pageCount)

            #if SELFTEST_SWIFT_APPS
                noteGrowth(by: pageCount, answering: result)
            #endif

            registers[general: Self.resultRegister] = result
            return nil
        }
    }

    /// Reads from the input `handle` names to `buffer`, waiting while there is nothing; returns how many
    /// bytes were read, or why none were.
    private func read(
        from handle: UInt64, to buffer: TrapCall.Buffer, in space: borrowing BoxAddressSpace
    ) -> UInt64 {
        guard let input = handles.input(named: handle) else {
            return TrapError.badHandle.registerValue
        }

        readingFrom = input
        defer { readingFrom = nil }

        return input.read(
            to: buffer, in: space, stoppingWhen: { self.isStopRequested },
            whileWaiting: { self.handles.setAwaitsAnswer($0) })
    }

    /// Maps `pageCount` pages of zeroes at the end of the box's heap; returns the heap's new end, or
    /// its end as it is for zero pages, or `noMemory` when the pages would reach the stack's guard or
    /// the box's budget cannot give them.
    private func growHeap(of space: inout BoxAddressSpace, by pageCount: UInt64) -> UInt64 {
        let pagesBelowStack =
            (BoxLayout.programArea.upperBound.rawValue - heapEnd.rawValue) / PageGeometry.pageByteCount

        guard pageCount > 0 else {
            return heapEnd.rawValue
        }

        guard pageCount <= pagesBelowStack else {
            return TrapError.noMemory.registerValue
        }

        do {
            try space.load(EmptyBytes(), at: heapEnd, pageCount: Int(pageCount), for: .boxData)
        } catch {
            return TrapError.noMemory.registerValue
        }

        heapEnd = heapEnd.advanced(by: pageCount * PageGeometry.pageByteCount)
        return heapEnd.rawValue
    }

    #if SELFTEST_SWIFT_APPS
        /// Counts a call for `pageCount` heap pages that got `result`.
        private func noteGrowth(by pageCount: UInt64, answering result: UInt64) {
            if result == TrapError.noMemory.registerValue {
                heapRefusalCount += 1
            } else {
                heapPageCount += pageCount
            }
        }
    #endif
}
