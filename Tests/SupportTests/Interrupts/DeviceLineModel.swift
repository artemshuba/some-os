import Support

/// A device, its line at the controller, and the tasks of the domain that drives it, each in the loop of a
/// driver: ask for an interrupt, take it or wait, and once woken begin again.
///
/// The device always has a cause for an interrupt, which comes when the line is enabled. A task asleep on a line
/// that is not enabled is one nobody will ever wake.
struct DeviceLineModel: StepModel {
    /// One thing a task, the device or the kernel does.
    enum Step {
        /// A task that does nothing asks for an interrupt, and takes it if it came.
        case look(task: Int)

        /// A task that found none waits.
        case wait(task: Int)

        /// A task's wait is cancelled.
        case cancel(task: Int)

        /// The device interrupts, if the line is enabled, and the scheduler delivers it.
        case interrupt

        /// An interrupt taken before the line was disabled is delivered after.
        case lateInterrupt

        /// The domain ends, and another life of it begins.
        case end

        /// The line's slot closes, and another domain gets the line.
        case close
    }

    /// What a task does.
    private enum TaskState {
        case idle

        /// It looked and found nothing.
        case hasLooked

        case asleep
    }

    private static let taskCount = 3
    private static let holder = SlotHolder.domain(1)

    /// The real bookkeeping.
    private var state = DeviceLineState<Int>()

    /// Whether the controller passes the line's interrupts on.
    private var isEnabled = false

    /// Interrupts delivered to an armed line that no task took yet: one at most.
    private var untakenCount = 0

    private var tasks = Array(repeating: TaskState.idle, count: taskCount)

    init() {}

    static func randomStep(from random: inout SplitMix) -> Step {
        let task = Int(random.next() % UInt64(taskCount))

        switch random.next() % 20 {
        case 0..<7: return .look(task: task)
        case 7..<13: return .wait(task: task)
        case 13, 14: return .cancel(task: task)
        case 15, 16, 17: return .interrupt
        case 18: return .lateInterrupt
        default: return random.next() % 2 == 0 ? .end : .close
        }
    }

    mutating func take(_ step: Step) -> String? {
        switch step {
        case .look(let task):
            return look(task) ?? complaintAboutTheLine

        case .wait(let task):
            guard tasks[task] == .hasLooked else {
                return nil
            }

            enableIfAsked()
            tasks[task] = .asleep
            wake(state.wait(ChannelWaiter(id: UInt64(task), holder: Self.holder, waiter: task)).map { [$0] } ?? [])

        case .cancel(let task):
            let isWaiting = tasks[task] == .asleep
            let cancelled = state.cancelWait(id: UInt64(task))

            guard cancelled == (isWaiting ? task : nil) else {
                return "a cancelled wait handed back the wrong task, or none"
            }

            wake(isWaiting ? [task] : [])

        case .interrupt:
            return interrupt() ?? complaintAboutTheLine

        case .lateInterrupt:
            guard !isEnabled, untakenCount == 0 else {
                return nil
            }

            wake(state.deliver())

        case .end:
            isEnabled = false
            untakenCount = 0
            tasks = Array(repeating: .idle, count: Self.taskCount)
            state.reset(droppingWaitersOf: Self.holder)

            return state.isAtRest ? nil : "the line is not at rest after its holder's end"

        case .close:
            isEnabled = false
            untakenCount = 0
            wake(state.close())

            return state.isAtRest ? complaintAboutTheLine : "a closed line is not at rest"
        }

        return complaintAboutTheLine
    }

    mutating func settle() -> String? {
        if tasks.contains(.asleep), let complaint = interrupt() {
            return complaint
        }

        return tasks.contains(.asleep) ? "a task sleeps past an interrupt" : nil
    }

    /// Has `task` ask for an interrupt, and take the one that came.
    private mutating func look(_ task: Int) -> String? {
        guard tasks[task] != .asleep else {
            return nil
        }

        enableIfAsked()
        let hasTaken = state.take()

        guard hasTaken == (untakenCount == 1) else {
            return hasTaken ? "an interrupt was taken that never came" : "an interrupt was lost"
        }

        untakenCount = 0
        tasks[task] = hasTaken ? .idle : .hasLooked
        return nil
    }

    /// The device interrupts: the handler disables the line, and the scheduler delivers it.
    private mutating func interrupt() -> String? {
        guard isEnabled else {
            return nil
        }

        isEnabled = false
        untakenCount += 1
        wake(state.deliver())
        return tasks.contains(.asleep) ? "an interrupt left a task asleep" : nil
    }

    private mutating func enableIfAsked() {
        if state.arm() {
            isEnabled = true
        }
    }

    /// Wakes `waking`, each of which begins again.
    private mutating func wake(_ waking: [Int]) {
        for task in waking {
            tasks[task] = .idle
        }
    }

    /// A task sleeps only while an interrupt may come.
    private var complaintAboutTheLine: String? {
        tasks.contains(.asleep) && !isEnabled ? "a task sleeps, and the line is not enabled" : nil
    }
}
