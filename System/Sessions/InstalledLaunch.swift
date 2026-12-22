import ProgramLibrary
import ShellSession
import StoreFormat
import Support
import someOS

/// A launch with a name the system does not ship: finds out what the data disk has under it, decides on the whole
/// request, and fetches the images.
///
/// Every image is there, and is a program a box can run, before the first box is made. So a line with a program
/// that is missing or broken starts none of the others. It never waits: the session asks it once a turn
/// (``advance()``) and goes on reading the console. Dropping it gives back the images it has, and the one that may
/// be on its way.
///
/// - Context: Boot thread.
final class InstalledLaunch {
    /// What a turn came to.
    enum Progress {
        /// The programs domain has not answered yet.
        case waiting

        /// An answer came, and another question went out.
        case moved

        /// The session refuses the request, as ``LaunchDecision`` says.
        case refused(ShellResult, stage: Int?)

        /// The program called `name` may run, and there is no image of it to run, for this reason.
        case unavailable(StaticString, name: [UInt8])

        /// Every stage may run, and its image is there.
        case ready([PreparedStage])
    }

    private let request: ShellLaunch
    private let rights: ShellRights
    private let source: ProgramSource

    /// What is known of the request's stages: for each the disk's program of its name, if it was found.
    private var entries: [ProgramEntry?]

    /// The positions and names still to look up, the next one last.
    private var unresolved: [(position: Int, name: StoreName)]

    /// The stages the session granted, until each is prepared; nil before it decided.
    private var granted: [LaunchDecision.Stage]?

    /// The stages that are ready, from the first on.
    private var prepared: [PreparedStage] = []

    /// The question that waits for its answer.
    private var inquiry: ProgramInquiry?

    /// The launch of `request` by a session with `rights`, that asks `source`; nil when the session decides without
    /// asking: it knows every name, or the request is none.
    init?(_ request: ShellLaunch, by rights: ShellRights, from source: ProgramSource) {
        let names = rights.namesToFind(in: request)

        guard !names.isEmpty else {
            return nil
        }

        self.request = request
        self.rights = rights
        self.source = source
        entries = Array(repeating: nil, count: names.map { $0.position }.reduce(0, max) + 1)
        unresolved = names.reversed()
        askForNextName()
    }

    /// One turn.
    func advance() -> Progress {
        guard let reply = inquiry?.poll() else {
            return .waiting
        }

        inquiry = nil
        return granted == nil ? resolve(with: reply) : prepare(with: reply)
    }

    // MARK: - Finding

    /// Takes the answer about the name asked last, and decides on the request once there is no other.
    private func resolve(with reply: consuming ProgramReply) -> Progress {
        let (position, name) = unresolved.removeLast()

        // A name the disk does not have is the session's to refuse. That the disk cannot be asked is no answer.
        if let refusal = reply.refusal, refusal != .noSuchProgram {
            return .unavailable(refusal.reason, name: Array(name.text.utf8))
        }

        entries[position] = reply.entry

        guard unresolved.isEmpty else {
            askForNextName()
            return .moved
        }

        switch rights.decision(on: request, installed: entries) {
        case .refused(let reason, let stage):
            return .refused(reason, stage: stage)

        case .granted(let stages):
            granted = stages
            return prepareNext(of: stages)
        }
    }

    private func askForNextName() {
        if let next = unresolved.last {
            inquiry = source.ask(.entryNamed(next.name))
        }
    }

    // MARK: - Fetching

    /// Prepares the shipped stages up to the next installed one, and asks for its image.
    private func prepareNext(of stages: [LaunchDecision.Stage]) -> Progress {
        while prepared.count < stages.count {
            let stage = stages[prepared.count]

            if case .installed(let entry) = stage.program {
                inquiry = source.ask(.image(entry.name))
                return .moved
            }

            if let next = stage.prepared {
                prepared.append(next)
            }
        }

        return .ready(prepared)
    }

    /// Takes the answer about the image of the next stage.
    private func prepare(with reply: consuming ProgramReply) -> Progress {
        guard let stages = granted else {
            return .waiting
        }

        var reply = reply
        let position = prepared.count
        let stage = stages[position]

        guard let entry = reply.entry, let buffer = reply.image.take() else {
            return .unavailable((reply.refusal ?? .incomplete).reason, name: stage.name)
        }

        // The image is of the newest revision, which may be another than the name was found in.
        if let reason = rights.refusal(of: entry, at: position) {
            return .refused(reason, stage: position)
        }

        do throws(ELFError) {
            guard let image = try StagedImage(buffer, byteCount: reply.imageByteCount) else {
                return .unavailable(ProgramRefusal.incomplete.reason, name: stage.name)
            }

            prepared.append(
                PreparedStage(installed: image, readsInput: entry.readsInput, name: stage.name, words: stage.words))
        } catch {
            return .unavailable(error.reason, name: stage.name)
        }

        return prepareNext(of: stages)
    }
}
