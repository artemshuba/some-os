import Arch
import Support

/// The boxes of one launch, in the order of their stages: starts them, stops them, says whether they have
/// ended and joins each exactly once. It knows nothing of the console. Whoever makes the stages decides
/// what each box is handed.
///
/// A single command is a group of one.
///
/// - Context: Boot thread, with the scheduler running.
struct ProgramGroup: ~Copyable {
    /// What one box of the group runs, and what it is handed.
    struct Stage {
        /// The name of the box and its thread.
        let name: StaticString

        let image: LaunchImage
        let words: BoxArguments

        /// The box's handles from 1, as ``HardwareDomain/start(_:loading:argument:words:handing:)`` takes
        /// them.
        let capabilities: [Capability?]
    }

    /// The boxes, in the order of their stages.
    let boxes: [HardwareDomain]

    /// Whether every box ran and has left the CPU for good. One that never got a thread has not.
    var hasEnded: Bool { boxes.allSatisfy { $0.endTick != nil } }

    /// Starts a box for every stage, the last one first, without giving way in between. If one of them
    /// gets no thread, every box is stopped before any of them has run: a stage must not run without
    /// the others. Each box still ends, so each can be joined.
    init(starting stages: [Stage]) {
        var started: [HardwareDomain] = []

        for stage in stages.reversed() {
            started.append(
                HardwareDomain.start(
                    stage.name, loading: stage.image.take(), words: stage.words,
                    handing: stage.capabilities))
        }

        boxes = started.reversed()

        if boxes.contains(where: { !$0.hasThread }) {
            stop()
        }
    }

    /// Asks every box to stop. One that already ended keeps its own ending.
    func stop() {
        for box in boxes {
            box.stop()
        }
    }

    /// Blocks until every box has ended, and says how each did, in the order of the stages.
    consuming func join() -> [DomainEnd] {
        boxes.map { $0.join() }
    }
}
