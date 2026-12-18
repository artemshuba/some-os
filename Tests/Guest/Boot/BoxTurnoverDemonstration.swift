import Arch
import Drivers
import Support

/// The boot's proof that a box gives back everything it took, and gets nothing another left behind:
/// more boxes than there are address space identifiers run one after another, each on page frames
/// the one before it dirtied, which it finds zeroed; and the kernel's free page frames, heap, thread
/// stacks and held identifiers are the same after them as before.
///
/// It writes one line, and panics instead when something did not come back.
///
/// - Context: Thread, after `Scheduler.start()`.
enum BoxTurnoverDemonstration {
    /// What the kernel holds that a box takes a share of.
    private struct Holdings: Equatable {
        let freePageCount: Int
        let heap: HeapStatistics
        let threadStacksInUse: Int
        let boxIdentifiersInUse: Int

        /// What the kernel holds now.
        static var now: Holdings {
            Holdings(
                freePageCount: KernelHeap.freePageCount, heap: KernelHeap.statistics,
                threadStacksInUse: KernelHeap.threadStacksInUse, boxIdentifiersInUse: KernelHeap.boxIdentifiersInUse)
        }
    }

    /// How many boxes run: more than the 255 identifiers, so every one is given back and taken
    /// again.
    private static let boxCount = 300

    /// The start of the demonstration's line.
    ///
    /// Part of the boot-test interface: the boot test requires `BOX_TURNOVER_LINE` in mk/boot-lines.mk.
    private static let lineStart: StaticString = "boxes: "

    private static let keptReason: StaticString = "boxes kept page frames, heap, stacks or identifiers after they ended"
    private static let failedReason: StaticString = "a box of the turnover found its pages dirty, or failed"

    /// Runs the boxes and writes the line.
    static func run(writingTo console: inout Console) {
        // A first box lets the heap take the regions every box needs, which it keeps.
        runOneBox()
        let before = Holdings.now

        for _ in 0..<boxCount {
            runOneBox()
        }

        guard Holdings.now == before else {
            panic(keptReason)
        }

        console.writeDiagnostic(lineStart)
        console.write(decimal: boxCount)
        console.write(" ran in turn, and every page frame, heap byte, thread stack and identifier came back\n")
    }

    /// Runs one box that checks its pages are zero and dirties them, and waits for it.
    private static func runOneBox() {
        let box = HardwareDomain.start("recycler", running: .recycler, handing: [])

        guard case .exited(status: 0) = box.join() else {
            panic(failedReason)
        }
    }
}
