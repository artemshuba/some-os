import Arch
import Support

/// A hardware domain, a box: a program at EL0 in an address space of its own, holding only the
/// capabilities it was handed.
///
/// A box runs on a kernel thread of its own, which makes its address space, loads its program,
/// runs it and serves its calls, all in thread context. Its calls may wait: the thread blocks, the
/// kernel does not. A fault ends the box, never the kernel. When the box ends, every page frame and
/// its address space identifier go back, and its console channels close.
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

    private static let unendedReason: StaticString = "a joined box has no ending"

    /// The box's name, for its thread and its lines.
    let name: StaticString

    /// What the box runs.
    private let program: BundledProgram

    /// What the box may use; handle `n` is element `n - 1`.
    private let capabilities: [Capability]

    /// The box's thread, from ``start(_:running:handing:)`` on.
    private var thread: KernelThread?

    /// How the box ended, once it has.
    private var ending: DomainEnd?

    private init(name: StaticString, program: BundledProgram, capabilities: [Capability]) {
        self.name = name
        self.program = program
        self.capabilities = capabilities
    }

    /// A box named `name` that runs `program` with `capabilities` and nothing else, started on a
    /// thread of its own.
    static func start(
        _ name: StaticString,
        running program: BundledProgram,
        handing capabilities: [Capability]
    ) -> HardwareDomain {
        let domain = HardwareDomain(name: name, program: program, capabilities: capabilities)
        domain.thread = Scheduler.spawn(name) { domain.ending = domain.live() }
        return domain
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

    /// Makes the box, runs it to its end, and gives back what it had.
    private func live() -> DomainEnd {
        defer { closeChannels() }

        var space: BoxAddressSpace

        do {
            space = try KernelHeap.makeBoxAddressSpace(pageCount: Self.budgetPageCount)
        } catch {
            return .notStarted(error)
        }

        let ending: DomainEnd

        do throws(BoxError) {
            try load(into: &space)
            ending = serve(space)
        } catch {
            ending = .notStarted(error)
        }

        KernelHeap.endBoxAddressSpace(space)
        return ending
    }

    /// Maps the program's bytes as code at the start of the region, and an empty stack at its top.
    private func load(into space: inout BoxAddressSpace) throws(BoxError) {
        let bytes = program.bytes
        try space.load(bytes, at: BoxLayout.programBase, pageCount: Self.pageCount(of: bytes.byteCount), for: .boxCode)
        try space.load(
            EmptyBytes(), at: BoxLayout.stack.lowerBound, pageCount: BoxLayout.stackPageCount, for: .boxData)
    }

    /// Runs the box until it exits or faults, serving its calls and giving way at every interrupt.
    private func serve(_ space: borrowing BoxAddressSpace) -> DomainEnd {
        let registers = BoxRegisters(entry: BoxLayout.programBase, stackTop: BoxLayout.stack.upperBound)

        while true {
            switch Machine.runBox(space, from: registers) {
            case .interrupt:
                Scheduler.yield()

            case .fault(let fault):
                return .faulted(fault)

            case .call:
                if let status = serveCall(in: space, with: registers) {
                    return .exited(status: status)
                }
            }
        }
    }

    // MARK: - Calls

    /// Serves the call in `registers` and puts its result in x0; returns the status when the call
    /// was `exit`.
    private func serveCall(in space: borrowing BoxAddressSpace, with registers: BoxRegisters) -> Int64? {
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
            guard case .console(let channel) = capability(named: handle) else {
                registers[general: Self.resultRegister] = TrapError.badHandle.registerValue
                return nil
            }

            let written = space.withBytes(of: buffer, for: .read) { channel.write($0) }
            registers[general: Self.resultRegister] = written.map { UInt64($0) } ?? TrapError.badAddress.registerValue
            return nil
        }
    }

    /// The capability `handle` names, or nil when it names none.
    private func capability(named handle: UInt64) -> Capability? {
        guard handle >= 1, handle <= UInt64(capabilities.count) else {
            return nil
        }

        return capabilities[Int(handle - 1)]
    }

    /// Closes every console channel the box held, so their readers stop.
    private func closeChannels() {
        for case .console(let channel) in capabilities {
            channel.close()
        }
    }

    /// How many pages `byteCount` bytes take, at least one.
    private static func pageCount(of byteCount: Int) -> Int {
        max(1, Int((PageGeometry.roundUp(UInt64(byteCount)) ?? 0) / PageGeometry.pageByteCount))
    }
}
